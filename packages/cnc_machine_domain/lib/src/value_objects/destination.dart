import 'package:equatable/equatable.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:meta/meta.dart';
import 'package:uuid/uuid.dart';

import 'labeled_point.dart';

/// Sealed base for all destination types in the system.
///
/// Three subtypes cover the three coordinate sources:
/// - [MachineDestination]: controller-managed EEPROM slots (G28/G30)
/// - [WellKnownDestination]: sender-managed enum-identified positions
/// - [NamedDestination]: user-created sender-managed positions
///
/// All destinations carry a label and optional coordinates, which is
/// enough for 3D visualization and manual "go to" navigation.
@immutable
sealed class Destination extends Equatable {
  /// Display label for this destination.
  String get label;

  /// Machine-space coordinates, if known.
  ///
  /// Null for [WellKnownDestination] when the operator has not yet
  /// configured coordinates. Always non-null for [MachineDestination]
  /// (from controller) and [NamedDestination] (required at creation).
  Point? get coordinates;

  /// This destination as a [LabeledPoint] for 3D visualization.
  ///
  /// Returns null when coordinates are not available.
  LabeledPoint? get labeledPoint {
    final coords = coordinates;
    if (coords == null) return null;
    return LabeledPoint(
      position: coords,
      label: label,
      category: LabeledPointCategory.destination,
    );
  }

  /// The key that names this destination among the routes to it and in
  /// the scene: its kind for a controller or well-known destination, its
  /// id for a named one. A destination keeps its key when its label or
  /// coordinates change.
  String get routeKey => switch (this) {
    MachineDestination(:final kind) => 'machine_${kind.name}',
    WellKnownDestination(:final kind) => 'wellknown_${kind.name}',
    NamedDestination(:final id) => id,
  };

  const Destination();
}

// ── Machine destinations ──────────────────────────────────────────────

/// Controller-managed stored positions (G28, G30).
///
/// Coordinates are read from the controller via `$#` and are not
/// stored in the profile. Only the display label persists.
enum MachineDestinationKind {
  /// G28 — Machine Home (park position).
  machineHome,

  /// G30 — Tool Change position.
  toolChange,
}

/// Default display labels for machine destination kinds.
const Map<MachineDestinationKind, String> machineDestinationDefaultLabels = {
  MachineDestinationKind.machineHome: 'Machine Home (G28)',
  MachineDestinationKind.toolChange: 'Tool Change (G30)',
};

@immutable
class MachineDestination extends Destination {
  final MachineDestinationKind kind;

  @override
  final String label;

  /// Coordinates from the controller (`$#`). Null until queried.
  @override
  final Point? coordinates;

  const MachineDestination({
    required this.kind,
    required this.label,
    this.coordinates,
  });

  /// Create with the default label for the given kind.
  factory MachineDestination.withDefaults(MachineDestinationKind kind) {
    return MachineDestination(
      kind: kind,
      label: machineDestinationDefaultLabels[kind]!,
    );
  }

  MachineDestination copyWith({
    MachineDestinationKind? kind,
    String? label,
    Point? coordinates,
  }) {
    return MachineDestination(
      kind: kind ?? this.kind,
      label: label ?? this.label,
      coordinates: coordinates ?? this.coordinates,
    );
  }

  @override
  List<Object?> get props => [kind, label, coordinates];

  @override
  String toString() =>
      'MachineDestination(kind: $kind, label: $label, '
      'coordinates: $coordinates)';
}

// ── Well-known destinations ───────────────────────────────────────────

/// Sender-managed positions with fixed enum identity.
///
/// Always present in every machine profile. Operators configure
/// coordinates and toggle [enabled], but cannot create or delete
/// well-known destinations.
enum WellKnownDestinationKind {
  /// Machine coordinates of the fixed TLS probe puck.
  toolSetter,

  /// Pre/post-flight pause location (default: "TLS Pre/Post Pause").
  preflightPause,
}

/// Default display labels for well-known destination kinds.
const Map<WellKnownDestinationKind, String> wellKnownDestinationDefaultLabels =
    {
      WellKnownDestinationKind.toolSetter: 'Tool Setter',
      WellKnownDestinationKind.preflightPause: 'TLS Pre/Post Pause',
    };

@immutable
class WellKnownDestination extends Destination {
  final WellKnownDestinationKind kind;

  @override
  final String label;

  /// XYZ in machine coordinates. Null means "not yet configured."
  @override
  final Point? coordinates;

  /// Whether automated workflows use this destination.
  ///
  /// Defaults to disabled. Disabling preserves coordinates —
  /// re-enabling restores the previous position.
  final bool enabled;

  const WellKnownDestination({
    required this.kind,
    required this.label,
    this.coordinates,
    this.enabled = false,
  });

  /// Create with default label and disabled state.
  factory WellKnownDestination.withDefaults(WellKnownDestinationKind kind) {
    return WellKnownDestination(
      kind: kind,
      label: wellKnownDestinationDefaultLabels[kind]!,
    );
  }

  WellKnownDestination copyWith({
    WellKnownDestinationKind? kind,
    String? label,
    Point? coordinates,
    bool? enabled,
  }) {
    return WellKnownDestination(
      kind: kind ?? this.kind,
      label: label ?? this.label,
      coordinates: coordinates ?? this.coordinates,
      enabled: enabled ?? this.enabled,
    );
  }

  @override
  List<Object?> get props => [kind, label, coordinates, enabled];

  @override
  String toString() =>
      'WellKnownDestination(kind: $kind, label: $label, '
      'coordinates: $coordinates, enabled: $enabled)';
}

// ── Named destinations ────────────────────────────────────────────────

/// User-created sender-managed destination.
///
/// Coordinates and name persist in the machine profile JSON. No limit
/// on count.
@immutable
class NamedDestination extends Destination {
  /// UUID, generated at creation.
  final String id;

  @override
  final String label;

  /// XYZ in machine coordinates. Required at creation.
  @override
  final Point coordinates;

  /// Whether automated workflows and the 3D scene include this
  /// destination. Defaults to enabled.
  final bool enabled;

  const NamedDestination({
    required this.id,
    required this.label,
    required this.coordinates,
    this.enabled = true,
  });

  /// Create with a generated UUID.
  factory NamedDestination.create({
    required String label,
    required Point coordinates,
    bool enabled = true,
  }) {
    return NamedDestination(
      id: const Uuid().v4(),
      label: label,
      coordinates: coordinates,
      enabled: enabled,
    );
  }

  NamedDestination copyWith({
    String? id,
    String? label,
    Point? coordinates,
    bool? enabled,
  }) {
    return NamedDestination(
      id: id ?? this.id,
      label: label ?? this.label,
      coordinates: coordinates ?? this.coordinates,
      enabled: enabled ?? this.enabled,
    );
  }

  @override
  List<Object> get props => [id, label, coordinates, enabled];

  @override
  String toString() =>
      'NamedDestination(id: $id, label: $label, '
      'coordinates: $coordinates, enabled: $enabled)';
}
