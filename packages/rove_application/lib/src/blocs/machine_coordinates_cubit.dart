import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:equatable/equatable.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:logging/logging.dart';
import 'package:meta/meta.dart';

import '../services/machine_message_distributor.dart';
import 'link_keyed.dart';

final _log = Logger('MachineCoordinatesCubit');

/// Cubit for managing machine coordinates (work position, machine position, offsets, coordinate systems)
/// Focused single-responsibility component for coordinate tracking only
///
/// The coordinates are facts of the link they were reported on
/// ([LinkKeyed]): they read [MachineCoordinatesInitial] while the link is
/// closed, and the next link starts from nothing.
class MachineCoordinatesCubit extends Cubit<MachineCoordinatesState>
    with LinkKeyed<MachineCoordinatesState> {
  final MachineMessageDistributor _messageDistributor;

  final ConnectionStateProvider _link;

  @override
  ConnectionStateProvider get link => _link;

  StreamSubscription<CoordinateUpdate>? _coordinateSubscription;

  MachineCoordinatesCubit(
    this._messageDistributor, {
    required ConnectionStateProvider link,
  }) : _link = link,
       super(const MachineCoordinatesInitial()) {
    followLink();
    _subscribeToCoordinateUpdates();
  }

  /// Subscribe to coordinate updates from message distributor
  void _subscribeToCoordinateUpdates() {
    _coordinateSubscription = _messageDistributor.coordinateUpdates.listen(
      (coordinateResult) {
        updateCoordinates(
          coordinateResult.workPosition,
          coordinateResult.machinePosition,
          workCoordinateOffsets: coordinateResult.workCoordinateOffsets,
          workCoordinateSystem: coordinateResult.workCoordinateSystem,
        );
      },
      onError: (Object error) {
        switch (error) {
          case TransportFailure():
            _log.severe(
              'Coordinate subscription transport failure: '
              '${error.message}',
              error.cause,
            );
          case ProtocolFailure():
            _log.severe(
              'Coordinate subscription protocol failure: '
              '${error.message}',
              error.cause,
            );
          case CommandRejection():
            _log.severe(
              'Coordinate subscription command rejected: '
              '${error.message}',
            );
          default:
            _log.severe('Coordinate subscription error', error);
        }
      },
    );
  }

  /// Update machine coordinates (work and machine positions, offsets, coordinate system)
  ///
  /// WCO and WCS are sticky — grblHAL only sends them when they change,
  /// so null means "no update this report", not "cleared". Previous
  /// values are retained until overwritten or the link closes.
  void updateCoordinates(
    Point? workPosition,
    Point? machinePosition, {
    Point? workCoordinateOffsets,
    WorkCoordinateSystem? workCoordinateSystem,
  }) {
    // Retain previous WCO/WCS when the current report omits them
    final (previousWco, previousWcs) = switch (state) {
      MachineCoordinatesUpdated(
        :final workCoordinateOffsets,
        :final workCoordinateSystem,
      ) =>
        (workCoordinateOffsets, workCoordinateSystem),
      MachineCoordinatesInitial() => (null, null),
    };
    final retainedWco = workCoordinateOffsets ?? previousWco;
    final retainedWcs = workCoordinateSystem ?? previousWcs;

    // grblHAL sends either WPos or MPos depending on $10 setting.
    // Derive the missing position from WCO: WPos = MPos - WCO.
    var resolvedWPos = workPosition;
    var resolvedMPos = machinePosition;
    if (retainedWco != null) {
      if (resolvedWPos == null && resolvedMPos != null) {
        resolvedWPos = Point.xyz(
          resolvedMPos.x - retainedWco.x,
          resolvedMPos.y - retainedWco.y,
          resolvedMPos.z - retainedWco.z,
        );
      } else if (resolvedMPos == null && resolvedWPos != null) {
        resolvedMPos = Point.xyz(
          resolvedWPos.x + retainedWco.x,
          resolvedWPos.y + retainedWco.y,
          resolvedWPos.z + retainedWco.z,
        );
      }
    }

    emit(
      MachineCoordinatesUpdated(
        workPosition: resolvedWPos,
        machinePosition: resolvedMPos,
        workCoordinateOffsets: retainedWco,
        workCoordinateSystem: retainedWcs,
      ),
    );
  }

  /// Update all coordinate data from realtime report
  void updateFromRealtimeReport({
    Point? machinePosition,
    Point? workPosition,
    Point? workCoordinateOffsets,
    WorkCoordinateSystem? workCoordinateSystem,
  }) {
    updateCoordinates(
      workPosition,
      machinePosition,
      workCoordinateOffsets: workCoordinateOffsets,
      workCoordinateSystem: workCoordinateSystem,
    );
  }

  @override
  Future<void> close() {
    _coordinateSubscription?.cancel();

    return super.close();
  }
}

/// States for machine coordinates management
@immutable
sealed class MachineCoordinatesState extends Equatable {
  const MachineCoordinatesState();

  /// Machine position, or null until a status report arrives.
  Point? get machinePosition => null;

  /// Active work coordinate system, or null until the controller reports
  /// one.
  WorkCoordinateSystem? get workCoordinateSystem => null;

  @override
  List<Object?> get props => [];
}

final class MachineCoordinatesInitial extends MachineCoordinatesState {
  const MachineCoordinatesInitial();
}

final class MachineCoordinatesUpdated extends MachineCoordinatesState {
  final Point? workPosition;
  @override
  final Point? machinePosition;
  final Point? workCoordinateOffsets;
  @override
  final WorkCoordinateSystem? workCoordinateSystem;

  const MachineCoordinatesUpdated({
    required this.workPosition,
    required this.machinePosition,
    this.workCoordinateOffsets,
    this.workCoordinateSystem,
  });

  @override
  List<Object?> get props => [
    workPosition,
    machinePosition,
    workCoordinateOffsets,
    workCoordinateSystem,
  ];
}
