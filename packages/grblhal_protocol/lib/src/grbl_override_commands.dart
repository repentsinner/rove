part of 'grbl_command_message.dart';

// ── Feed override commands (0x90–0x94) ──────────────────────────────

/// Feed rate override commands per grblHAL real-time command protocol.
///
/// These single-byte commands adjust the active feed rate override
/// percentage without buffering or flow control.
sealed class GrblFeedOverrideCommand extends GrblRealtimeCommand {
  const GrblFeedOverrideCommand();
}

/// Reset feed override to 100%
final class GrblFeedOverrideReset extends GrblFeedOverrideCommand {
  const GrblFeedOverrideReset();

  @override
  List<int> toRawBytes() => const [0x90];

  @override
  List<Object?> get props => [];

  @override
  String toString() => 'GrblFeedOverrideReset()';
}

/// Increase feed override by 10%
final class GrblFeedOverrideCoarseIncrease extends GrblFeedOverrideCommand {
  const GrblFeedOverrideCoarseIncrease();

  @override
  List<int> toRawBytes() => const [0x91];

  @override
  List<Object?> get props => [];

  @override
  String toString() => 'GrblFeedOverrideCoarseIncrease()';
}

/// Decrease feed override by 10%
final class GrblFeedOverrideCoarseDecrease extends GrblFeedOverrideCommand {
  const GrblFeedOverrideCoarseDecrease();

  @override
  List<int> toRawBytes() => const [0x92];

  @override
  List<Object?> get props => [];

  @override
  String toString() => 'GrblFeedOverrideCoarseDecrease()';
}

/// Increase feed override by 1%
final class GrblFeedOverrideFineIncrease extends GrblFeedOverrideCommand {
  const GrblFeedOverrideFineIncrease();

  @override
  List<int> toRawBytes() => const [0x93];

  @override
  List<Object?> get props => [];

  @override
  String toString() => 'GrblFeedOverrideFineIncrease()';
}

/// Decrease feed override by 1%
final class GrblFeedOverrideFineDecrease extends GrblFeedOverrideCommand {
  const GrblFeedOverrideFineDecrease();

  @override
  List<int> toRawBytes() => const [0x94];

  @override
  List<Object?> get props => [];

  @override
  String toString() => 'GrblFeedOverrideFineDecrease()';
}

// ── Rapid override commands (0x95–0x97) ─────────────────────────────

/// Rapid traverse override commands per grblHAL real-time command protocol.
///
/// Rapid overrides use discrete percentage levels (100%, 50%, 25%)
/// rather than incremental adjustments.
sealed class GrblRapidOverrideCommand extends GrblRealtimeCommand {
  const GrblRapidOverrideCommand();
}

/// Reset rapid override to 100%
final class GrblRapidOverrideReset extends GrblRapidOverrideCommand {
  const GrblRapidOverrideReset();

  @override
  List<int> toRawBytes() => const [0x95];

  @override
  List<Object?> get props => [];

  @override
  String toString() => 'GrblRapidOverrideReset()';
}

/// Set rapid override to 50%
final class GrblRapidOverrideHalf extends GrblRapidOverrideCommand {
  const GrblRapidOverrideHalf();

  @override
  List<int> toRawBytes() => const [0x96];

  @override
  List<Object?> get props => [];

  @override
  String toString() => 'GrblRapidOverrideHalf()';
}

/// Set rapid override to 25%
final class GrblRapidOverrideQuarter extends GrblRapidOverrideCommand {
  const GrblRapidOverrideQuarter();

  @override
  List<int> toRawBytes() => const [0x97];

  @override
  List<Object?> get props => [];

  @override
  String toString() => 'GrblRapidOverrideQuarter()';
}

// ── Spindle override commands (0x99–0x9E) ───────────────────────────

/// Spindle speed override commands per grblHAL real-time command protocol.
///
/// These single-byte commands adjust the active spindle speed override
/// percentage, or stop the spindle entirely.
sealed class GrblSpindleOverrideCommand extends GrblRealtimeCommand {
  const GrblSpindleOverrideCommand();
}

/// Reset spindle override to 100%
final class GrblSpindleOverrideReset extends GrblSpindleOverrideCommand {
  const GrblSpindleOverrideReset();

  @override
  List<int> toRawBytes() => const [0x99];

  @override
  List<Object?> get props => [];

  @override
  String toString() => 'GrblSpindleOverrideReset()';
}

/// Increase spindle override by 10%
final class GrblSpindleOverrideCoarseIncrease
    extends GrblSpindleOverrideCommand {
  const GrblSpindleOverrideCoarseIncrease();

  @override
  List<int> toRawBytes() => const [0x9A];

  @override
  List<Object?> get props => [];

  @override
  String toString() => 'GrblSpindleOverrideCoarseIncrease()';
}

/// Decrease spindle override by 10%
final class GrblSpindleOverrideCoarseDecrease
    extends GrblSpindleOverrideCommand {
  const GrblSpindleOverrideCoarseDecrease();

  @override
  List<int> toRawBytes() => const [0x9B];

  @override
  List<Object?> get props => [];

  @override
  String toString() => 'GrblSpindleOverrideCoarseDecrease()';
}

/// Increase spindle override by 1%
final class GrblSpindleOverrideFineIncrease extends GrblSpindleOverrideCommand {
  const GrblSpindleOverrideFineIncrease();

  @override
  List<int> toRawBytes() => const [0x9C];

  @override
  List<Object?> get props => [];

  @override
  String toString() => 'GrblSpindleOverrideFineIncrease()';
}

/// Decrease spindle override by 1%
final class GrblSpindleOverrideFineDecrease extends GrblSpindleOverrideCommand {
  const GrblSpindleOverrideFineDecrease();

  @override
  List<int> toRawBytes() => const [0x9D];

  @override
  List<Object?> get props => [];

  @override
  String toString() => 'GrblSpindleOverrideFineDecrease()';
}

/// Stop spindle immediately
final class GrblSpindleOverrideStop extends GrblSpindleOverrideCommand {
  const GrblSpindleOverrideStop();

  @override
  List<int> toRawBytes() => const [0x9E];

  @override
  List<Object?> get props => [];

  @override
  String toString() => 'GrblSpindleOverrideStop()';
}
