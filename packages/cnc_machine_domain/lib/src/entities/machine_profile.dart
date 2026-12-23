import 'package:equatable/equatable.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:meta/meta.dart';

import '../value_objects/destination.dart';
import '../value_objects/machine_front.dart';
import 'connection_state.dart';

/// Machine profile configuration data - UUID-based with name and controller address.
///
/// Stores well-known destinations (enum-keyed, always present) and
/// user-created named destinations (ordered list). Machine destinations
/// (G28/G30) are not stored — their coordinates come from the controller
/// via `$#`.
@immutable
class MachineProfile extends Equatable {
  final String id; // UUID for stable identity
  final String name;
  final String controllerAddress;

  /// Controller backend detected on the last successful connection
  /// (§spec:backend-detection). Informational display data only — connections always
  /// detect the backend in-band; this never selects anything.
  final ControllerBackend? detectedBackend;

  /// Distance in mm from Z home (Z=0) defining the safe clearance zone.
  /// When > 0, joystick feed rate is reduced below this height.
  /// 0.0 means disabled (no clearance zone).
  final double clearanceHeightOffset;

  /// Side of the machine the operator works from. The 3D view treats it as
  /// the front: its default views, its navigation cube, and the edges a
  /// loaded model's dimensions run along (§spec:camera-front-bias).
  final MachineFront machineFront;

  /// Operator program folder on the grblHAL host filesystem — the Rove
  /// analog of LinuxCNC's PROGRAM_PREFIX (§spec:program-library). Null when
  /// unset; the operator picks a directory via the Settings folder picker.
  final String? programDirectory;

  /// User-defined labels for fixture slots, keyed by system number (0=G54..5=G59).
  final Map<int, String> fixtureLabels;

  /// Well-known destinations keyed by kind. Every profile carries all kinds.
  final Map<WellKnownDestinationKind, WellKnownDestination>
  wellKnownDestinations;

  /// User-created named destinations in profile order.
  final List<NamedDestination> namedDestinations;

  /// User-defined labels for machine destinations (G28/G30).
  final Map<MachineDestinationKind, String> machineDestinationLabels;

  MachineProfile({
    required this.id,
    required this.name,
    required this.controllerAddress,
    this.detectedBackend,
    this.clearanceHeightOffset = 0.0,
    this.machineFront = MachineFront.standard,
    this.programDirectory,
    Map<int, String> fixtureLabels = const {},
    Map<WellKnownDestinationKind, WellKnownDestination>? wellKnownDestinations,
    List<NamedDestination> namedDestinations = const [],
    Map<MachineDestinationKind, String>? machineDestinationLabels,
  }) : fixtureLabels = Map.unmodifiable(fixtureLabels),
       wellKnownDestinations = Map.unmodifiable(
         wellKnownDestinations ?? _defaultWellKnownDestinations(),
       ),
       namedDestinations = List.unmodifiable(namedDestinations),
       machineDestinationLabels = Map.unmodifiable(
         machineDestinationLabels ?? _defaultMachineDestinationLabels(),
       );

  /// Default well-known destinations: all kinds, disabled, no coordinates.
  static Map<WellKnownDestinationKind, WellKnownDestination>
  _defaultWellKnownDestinations() {
    return {
      for (final kind in WellKnownDestinationKind.values)
        kind: WellKnownDestination.withDefaults(kind),
    };
  }

  /// Default machine destination labels from the constant map.
  static Map<MachineDestinationKind, String>
  _defaultMachineDestinationLabels() {
    return {
      for (final kind in MachineDestinationKind.values)
        kind: machineDestinationDefaultLabels[kind]!,
    };
  }

  // ── Well-known destination accessors ──────────────────────────────

  /// The Tool Setter well-known destination.
  WellKnownDestination get toolSetter =>
      wellKnownDestinations[WellKnownDestinationKind.toolSetter]!;

  /// The Preflight Pause (Dust Shoe) well-known destination.
  WellKnownDestination get preflightPause =>
      wellKnownDestinations[WellKnownDestinationKind.preflightPause]!;

  // ── Named destination management ──────────────────────────────────

  /// Find a named destination by ID.
  NamedDestination? getNamedDestinationById(String destinationId) {
    for (final dest in namedDestinations) {
      if (dest.id == destinationId) return dest;
    }
    return null;
  }

  /// Add a named destination to the end of the list.
  MachineProfile addNamedDestination(NamedDestination destination) {
    final updated = List<NamedDestination>.from(namedDestinations)
      ..add(destination);
    return copyWith(namedDestinations: updated);
  }

  /// Update a named destination by ID, preserving order.
  MachineProfile updateNamedDestination(
    String destinationId,
    NamedDestination updatedDestination,
  ) {
    final updated = namedDestinations.map((dest) {
      return dest.id == destinationId ? updatedDestination : dest;
    }).toList();
    return copyWith(namedDestinations: updated);
  }

  /// Remove a named destination by ID.
  MachineProfile removeNamedDestination(String destinationId) {
    final updated = namedDestinations
        .where((dest) => dest.id != destinationId)
        .toList();
    return copyWith(namedDestinations: updated);
  }

  /// Reorder named destinations.
  MachineProfile reorderNamedDestinations(int oldIndex, int newIndex) {
    final updated = List<NamedDestination>.from(namedDestinations);
    final dest = updated.removeAt(oldIndex);
    updated.insert(newIndex, dest);
    return copyWith(namedDestinations: updated);
  }

  // ── Well-known destination management ─────────────────────────────

  /// Update a well-known destination by kind.
  MachineProfile updateWellKnownDestination(WellKnownDestination destination) {
    final updated = Map<WellKnownDestinationKind, WellKnownDestination>.from(
      wellKnownDestinations,
    );
    updated[destination.kind] = destination;
    return copyWith(wellKnownDestinations: updated);
  }

  // ── Merge for visualization ───────────────────────────────────────

  /// Merge all destination types into a single list for visualization
  /// and manual navigation.
  ///
  /// Order: machine destinations first (when coordinates available),
  /// then enabled well-known destinations with non-null coordinates,
  /// then named destinations in profile order.
  ///
  /// [machineCoordinates] supplies G28/G30 positions from the controller.
  List<Destination> allDestinations({
    Map<MachineDestinationKind, Point>? machineCoordinates,
  }) {
    final result = <Destination>[];

    // Machine destinations (G28/G30) with coordinates from controller
    for (final kind in MachineDestinationKind.values) {
      final label =
          machineDestinationLabels[kind] ??
          machineDestinationDefaultLabels[kind]!;
      final coords = machineCoordinates?[kind];
      if (coords != null) {
        result.add(
          MachineDestination(kind: kind, label: label, coordinates: coords),
        );
      }
    }

    // Enabled well-known destinations with coordinates
    for (final wk in wellKnownDestinations.values) {
      if (wk.enabled && wk.coordinates != null) {
        result.add(wk);
      }
    }

    // User-created named destinations (only enabled ones)
    result.addAll(namedDestinations.where((d) => d.enabled));

    return result;
  }

  // ── copyWith ──────────────────────────────────────────────────────

  MachineProfile copyWith({
    String? id,
    String? name,
    String? controllerAddress,
    ControllerBackend? detectedBackend,
    double? clearanceHeightOffset,
    MachineFront? machineFront,
    String? programDirectory,
    Map<int, String>? fixtureLabels,
    Map<WellKnownDestinationKind, WellKnownDestination>? wellKnownDestinations,
    List<NamedDestination>? namedDestinations,
    Map<MachineDestinationKind, String>? machineDestinationLabels,
  }) {
    return MachineProfile(
      id: id ?? this.id,
      name: name ?? this.name,
      controllerAddress: controllerAddress ?? this.controllerAddress,
      detectedBackend: detectedBackend ?? this.detectedBackend,
      clearanceHeightOffset:
          clearanceHeightOffset ?? this.clearanceHeightOffset,
      machineFront: machineFront ?? this.machineFront,
      programDirectory: programDirectory ?? this.programDirectory,
      fixtureLabels: fixtureLabels ?? this.fixtureLabels,
      wellKnownDestinations:
          wellKnownDestinations ?? this.wellKnownDestinations,
      namedDestinations: namedDestinations ?? this.namedDestinations,
      machineDestinationLabels:
          machineDestinationLabels ?? this.machineDestinationLabels,
    );
  }

  @override
  List<Object?> get props => [
    id,
    name,
    controllerAddress,
    detectedBackend,
    clearanceHeightOffset,
    machineFront,
    programDirectory,
    fixtureLabels,
    wellKnownDestinations,
    namedDestinations,
    machineDestinationLabels,
  ];
}
