import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:equatable/equatable.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:logging/logging.dart';
import 'package:meta/meta.dart';

import '../services/machine_message_distributor.dart';
import 'link_keyed.dart';

final _log = Logger('FixtureTableCubit');

/// Maps G-code number to [MachineDestinationKind].
MachineDestinationKind? _kindFromGCode(int gCodeNumber) =>
    switch (gCodeNumber) {
      28 => MachineDestinationKind.machineHome,
      30 => MachineDestinationKind.toolChange,
      _ => null,
    };

/// The G-code number that stores [kind], the key its label has in a
/// profile's fixture labels.
int _gCodeOf(MachineDestinationKind kind) => switch (kind) {
  MachineDestinationKind.machineHome => 28,
  MachineDestinationKind.toolChange => 30,
};

/// Cubit tracking the full WCS fixture offset table (G54-G59.3) and
/// controller-managed home positions (G28/G30).
///
/// Subscribes to [FixtureOffsetUpdate] from the distributor, which arrive
/// after a `$#` query. The offsets are the controller's; the labels are the
/// active profile's, read from [ProfileRepository] each time the table is
/// built, so a label edit or a profile switch shows at once
/// (§spec:derived-state).
///
/// The offsets and home positions are facts of the link they were
/// reported on ([LinkKeyed]). While the link is closed, and on the next
/// link until it reports its own, the table holds the profile's labels
/// and no reported offset. A controller that reports a restart on the
/// open link may hold other offsets than it reported before, so the
/// table drops them, as the controller fact cache drops its facts, until the
/// refresh asks again. The configuration owed again with no restart, as
/// after a report mask rewritten from another sender, keeps them.
class FixtureTableCubit extends Cubit<FixtureTableState>
    with LinkKeyed<FixtureTableState> {
  final MachineMessageDistributor _distributor;
  final CommunicationRepository _communicationRepository;
  final ProfileRepository? _profileRepository;
  StreamSubscription<FixtureOffsetUpdate>? _subscription;
  StreamSubscription<FirmwareWelcomeUpdate>? _restartSubscription;
  StreamSubscription<MachineProfile?>? _profileSubscription;

  final ConnectionStateProvider _link;

  @override
  ConnectionStateProvider get link => _link;

  /// What the controller reported on the open link.
  final LinkFact<_Reported> _reported = LinkFact<_Reported>();

  static const _Reported _nothingReported = (offsets: {}, homeCoordinates: {});

  FixtureTableCubit(
    this._distributor,
    this._communicationRepository, {
    required ConnectionStateProvider link,
    ProfileRepository? profileRepository,
  }) : _link = link,
       _profileRepository = profileRepository,
       super(FixtureTableState()) {
    followLink();
    _subscription = _distributor.fixtureOffsetUpdates.listen(
      _onFixtureOffset,
      onError: (Object error) {
        switch (error) {
          case TransportFailure():
            _log.severe(
              'Fixture offset transport failure: '
              '${error.message}',
              error.cause,
            );
          case ProtocolFailure():
            _log.severe(
              'Fixture offset protocol failure: '
              '${error.message}',
              error.cause,
            );
          case CommandRejection():
            _log.severe('Fixture offset command rejected: ${error.message}');
          default:
            _log.severe('Fixture offset stream error', error);
        }
      },
    );
    _restartSubscription = _distributor.firmwareWelcomeUpdates.listen(
      (_) => _forgetReported(),
    );
    _profileSubscription = _profileRepository?.activeProfileStream.listen(
      (_) => _rebuild(),
    );
    _rebuild();
  }

  /// The table [unknown] last built, with the labels it was built from.
  ({Map<int, String> labels, FixtureTableState table})? _unknown;

  /// The labels alone: the table while the link has reported nothing.
  ///
  /// The table is held while the profile's labels are the ones it was
  /// built from, so every read in that time gets one instance. A memo
  /// keyed by the identity of the home positions would otherwise compute
  /// again on every read (§spec:memoized-derivations).
  @override
  FixtureTableState get unknown {
    final labels = _labels;
    final held = _unknown;
    if (held != null && identical(held.labels, labels)) return held.table;
    final table = _table(_nothingReported);
    _unknown = (labels: labels, table: table);
    return table;
  }

  /// The active profile's fixture labels, by system number.
  Map<int, String> get _labels =>
      _profileRepository?.activeProfile?.fixtureLabels ?? const {};

  /// Adds [change] to what the open link reported. A report on a closed
  /// link is not held, and the first report of a link starts from
  /// nothing, so it is not added to the last link's table.
  void _report(_Reported Function(_Reported reported) change) {
    final generation = openLinkGeneration;
    if (generation == null) return;
    _reported.hold(
      change(_reported.read(generation) ?? _nothingReported),
      generation,
    );
    _rebuild();
  }

  void _onFixtureOffset(FixtureOffsetUpdate result) {
    if (result.isWorkCoordinateSystem) {
      _report(
        (reported) => (
          offsets: {...reported.offsets, result.systemNumber: result.offset},
          homeCoordinates: reported.homeCoordinates,
        ),
      );
    } else if (result.gCodeNumber == 28 || result.gCodeNumber == 30) {
      _onHomePosition(result);
    }
    // G92 and other non-WCS, non-home offsets are ignored.
  }

  void _onHomePosition(FixtureOffsetUpdate result) {
    final kind = _kindFromGCode(result.gCodeNumber);
    if (kind == null) return;

    final coordinates = result.offset;
    _log.info(
      'G${result.gCodeNumber} home position received: '
      '${coordinates.x}, ${coordinates.y}, ${coordinates.z}',
    );

    _report(
      (reported) => (
        offsets: reported.offsets,
        homeCoordinates: {...reported.homeCoordinates, kind: coordinates},
      ),
    );
  }

  /// Builds the table from the controller's offsets and the active
  /// profile's labels. A labelled slot the controller has not reported
  /// shows at a zero offset.
  void _rebuild() {
    if (isClosed) return;
    emit(_table(_reported.read(openLinkGeneration) ?? _nothingReported));
  }

  /// Returns the table for what the controller [reported] under the
  /// active profile's labels.
  FixtureTableState _table(_Reported reported) {
    final (:offsets, :homeCoordinates) = reported;
    final labels = _labels;

    final slots = <int, FixtureSlot>{
      for (final MapEntry(key: systemNumber, value: offset) in offsets.entries)
        systemNumber: FixtureSlot(
          systemNumber: systemNumber,
          offset: offset,
          label: labels[systemNumber],
        ),
    };
    for (final MapEntry(key: number, value: label) in labels.entries) {
      if (_kindFromGCode(number) != null) continue;
      slots.putIfAbsent(
        number,
        () => FixtureSlot(
          systemNumber: number,
          offset: Point.xyz(0, 0, 0),
          label: label,
        ),
      );
    }

    final homePositions = <MachineDestinationKind, MachineDestination>{
      for (final MapEntry(key: kind, value: coordinates)
          in homeCoordinates.entries)
        kind: MachineDestination(
          kind: kind,
          label:
              labels[_gCodeOf(kind)] ?? machineDestinationDefaultLabels[kind]!,
          coordinates: coordinates,
        ),
    };

    return FixtureTableState(slots: slots, homePositions: homePositions);
  }

  /// Store the current machine position as a home position.
  ///
  /// Sends `G28.1` or `G30.1` to the controller. The accepted line owes
  /// the offsets through the fact refresh, whose answer brings the stored
  /// position back through [_onHomePosition] (§spec:derived-state).
  Future<void> storeHomePosition(int gCodeNumber) async {
    if (gCodeNumber != 28 && gCodeNumber != 30) {
      throw ArgumentError.value(gCodeNumber, 'gCodeNumber', 'Must be 28 or 30');
    }

    final command = 'G$gCodeNumber.1';
    _log.info('Storing home position: $command');

    await _communicationRepository.sendCommand(SystemCommand(command));
  }

  /// Drops the offsets and home positions the controller reported. The
  /// profile's labels stay, since the profile owns them.
  void _forgetReported() {
    _reported.forget();
    _rebuild();
  }

  @override
  Future<void> close() {
    _subscription?.cancel();
    _restartSubscription?.cancel();
    _profileSubscription?.cancel();

    return super.close();
  }
}

/// The WCS offsets by system number, and the home positions, as the
/// controller reported them.
typedef _Reported = ({
  Map<int, Point> offsets,
  Map<MachineDestinationKind, Point> homeCoordinates,
});

@immutable
class FixtureTableState extends Equatable {
  /// Fixture slots keyed by system number (0=G54..5=G59, 6=G59.1..8=G59.3).
  final Map<int, FixtureSlot> slots;

  /// Controller-managed home positions keyed by [MachineDestinationKind].
  final Map<MachineDestinationKind, MachineDestination> homePositions;

  FixtureTableState({
    Map<int, FixtureSlot> slots = const {},
    Map<MachineDestinationKind, MachineDestination> homePositions = const {},
  }) : slots = Map.unmodifiable(slots),
       homePositions = Map.unmodifiable(homePositions);

  /// All slots that have a non-zero offset (have been set on the controller).
  List<FixtureSlot> get activeSlots =>
      slots.values.where((s) => s.hasOffset).toList()
        ..sort((a, b) => a.systemNumber.compareTo(b.systemNumber));

  FixtureTableState copyWith({
    Map<int, FixtureSlot>? slots,
    Map<MachineDestinationKind, MachineDestination>? homePositions,
  }) => FixtureTableState(
    slots: slots ?? this.slots,
    homePositions: homePositions ?? this.homePositions,
  );

  @override
  List<Object> get props => [slots, homePositions];
}
