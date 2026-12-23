import 'package:equatable/equatable.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:meta/meta.dart';

/// A single machine-definition row, rendered by the Profile panel.
///
/// Backend-neutral and self-describing: each backend's configuration
/// adapter fills the fields it can. grblHAL fills every field from its
/// `$ES` setting metadata and marks the entry editable (settings are
/// live and persistent); LinuxCNC fills [path] and [value] from the INI
/// and the rest from a curated catalog, marking the entry read-only
/// (definition is static startup configuration). Completeness and
/// editability are per-entry data — the panel branches on the flags, not
/// on the backend (§spec:machine-definition-status-split).
@immutable
class DefinitionEntry extends Equatable {
  /// Stable identifier for the entry, scoped to its backend and shown to
  /// the operator. For grblHAL this is the `$<n>` setting token; for
  /// LinuxCNC it is the INI `SECTION.KEY` path.
  final String path;

  /// The controller setting an edit of this entry writes to, or null when
  /// the entry is not backed by a writable setting.
  final int? settingId;

  /// Human-readable label. grblHAL sources it from `$ES` metadata;
  /// LinuxCNC from the curated catalog, falling back to the raw [path].
  final String label;

  /// Current value as a display string.
  final String value;

  /// Optional unit (e.g. `mm/min`, `mm`).
  final String? unit;

  /// Optional data-type hint (e.g. `decimal`, `bool`).
  final String? type;

  /// Optional lower bound for an editable numeric entry.
  final double? min;

  /// Optional upper bound for an editable numeric entry.
  final double? max;

  /// Group heading the entry sorts under in the Profile panel.
  final String group;

  /// Whether the entry can be edited in place. grblHAL settings are
  /// editable (a write takes effect and persists); LinuxCNC definition
  /// is read-only.
  final bool editable;

  /// Whether an edit is safe only while the machine is idle. The backend
  /// decides: it knows which of its settings affect motion or safety.
  final bool requiresIdle;

  const DefinitionEntry({
    required this.path,
    required this.label,
    required this.value,
    required this.group,
    this.settingId,
    this.unit,
    this.type,
    this.min,
    this.max,
    this.editable = false,
    this.requiresIdle = false,
  });

  @override
  List<Object?> get props => [
    path,
    settingId,
    label,
    value,
    unit,
    type,
    min,
    max,
    group,
    editable,
    requiresIdle,
  ];
}

/// Backend-neutral machine *definition* — the static half of the
/// state/definition split (§spec:machine-definition-status-split).
///
/// Where the live status model carries position, modes, and overrides
/// (streamed, never cached), [MachineDefinition] carries the machine's
/// stationary configuration: per-axis maximum rate, travel, and
/// acceleration, read once per connection. It is *semantic* — definition
/// is exposed by meaning ("the max rate for X"), never as a grbl
/// `$`-register shape. Each backend's configuration adapter populates it
/// from whatever that backend exposes: grblHAL from its `$`-settings,
/// LinuxCNC from its INI and status channel.
///
/// Absence is honest and per-entry: a value the backend does not provide
/// reads null — LinuxCNC supplies no acceleration on any wire, so
/// [axisAcceleration] is null for a LinuxCNC machine and never faked.
///
/// [entries] is the neutral row list the Profile panel renders. The
/// semantic accessors are the typed consumer path (jog reads
/// [axisMaxRate]); [entries] is the display path.
@immutable
class MachineDefinition extends Equatable {
  /// Per-axis maximum rate in mm/min.
  final Map<Axis, double> axisMaxRates;

  /// Per-axis maximum travel in mm.
  final Map<Axis, double> axisMaxTravels;

  /// Per-axis acceleration in mm/sec². Empty when the backend reports no
  /// acceleration (LinuxCNC).
  final Map<Axis, double> axisAccelerations;

  /// Neutral display rows for the Profile panel.
  final List<DefinitionEntry> entries;

  /// [Axis] keys carry no primitive equality, so the per-axis maps
  /// cannot be const; the constructor is therefore non-const and wraps
  /// each map unmodifiable for safe sharing.
  MachineDefinition({
    Map<Axis, double> axisMaxRates = const {},
    Map<Axis, double> axisMaxTravels = const {},
    Map<Axis, double> axisAccelerations = const {},
    List<DefinitionEntry> entries = const [],
  }) : axisMaxRates = Map.unmodifiable(axisMaxRates),
       axisMaxTravels = Map.unmodifiable(axisMaxTravels),
       axisAccelerations = Map.unmodifiable(axisAccelerations),
       entries = List.unmodifiable(entries);

  /// Per-axis maximum rate as a [FeedRate], or null when unreported.
  /// The jog domain resolves its dispatch feed from this (§spec:jogging, §spec:machine-definition-status-split).
  FeedRate? axisMaxRate(Axis axis) {
    final rate = axisMaxRates[axis];
    if (rate == null) return null;
    return FeedRate.mmPerMin(rate);
  }

  /// Per-axis maximum travel in mm, or null when unreported.
  double? axisMaxTravel(Axis axis) => axisMaxTravels[axis];

  /// Per-axis acceleration in mm/sec², or null when unreported. Always
  /// null for backends that carry no acceleration (LinuxCNC); display
  /// only, jog needs only the rate.
  double? axisAcceleration(Axis axis) => axisAccelerations[axis];

  @override
  List<Object?> get props => [
    axisMaxRates,
    axisMaxTravels,
    axisAccelerations,
    entries,
  ];
}
