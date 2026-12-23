import 'package:meta/meta.dart';

/// Domain-level button actions from a CNC pendant.
///
/// Maps to physical pendant buttons without exposing USB HID protocol
/// details. The infrastructure adapter translates device-specific button
/// codes to these domain actions.
enum PendantButtonAction {
  none,
  reset,
  stop,
  startPause,
  feedPlus,
  feedMinus,
  spindlePlus,
  spindleMinus,
  machineHome,
  safeZ,
  workHome,
  spindleToggle,
  functionModifier,
  probeZ,
  modeContinuous,
  modeStep,
  macro1,
  macro2,
  macro3,
  macro4,
  macro5,
  macro6,
  macro7,
  macro8,
  macro9,
  macro10,
}

/// Axis selected on the pendant's rotary switch.
enum PendantJogAxis { off, x, y, z }

/// Jog rate selected on the pendant's rotary feed selector.
///
/// Each physical position has a step-mode increment (inches) and a
/// continuous-mode feed percentage. The "Lead" position (spindle-
/// synchronous) has null for both.
@immutable
class PendantJogRate {
  const PendantJogRate({
    required this.stepSizeInches,
    required this.continuousPercent,
  });

  /// Jog increment in inches for step mode, or null for Lead mode.
  final double? stepSizeInches;

  /// Feed override percentage for continuous mode, or null for Lead mode.
  final int? continuousPercent;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PendantJogRate &&
          other.stepSizeInches == stepSizeInches &&
          other.continuousPercent == continuousPercent;

  @override
  int get hashCode => Object.hash(stepSizeInches, continuousPercent);

  @override
  String toString() =>
      'PendantJogRate('
      'stepSizeInches: $stepSizeInches, '
      'continuousPercent: $continuousPercent)';
}

/// A single decoded input event from the pendant.
///
/// Combines the button press, axis selector position, jog rate selector
/// position, and jog wheel delta into one immutable snapshot.
@immutable
class PendantInputEvent {
  const PendantInputEvent({
    required this.button,
    required this.axis,
    required this.jogRate,
    required this.jogDelta,
  });

  /// The button pressed (or [PendantButtonAction.none]).
  final PendantButtonAction button;

  /// The axis selector position.
  final PendantJogAxis axis;

  /// The jog rate selector position.
  final PendantJogRate jogRate;

  /// Signed jog wheel delta (-128..+127). Zero when axis is off.
  final int jogDelta;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PendantInputEvent &&
          other.button == button &&
          other.axis == axis &&
          other.jogRate == jogRate &&
          other.jogDelta == jogDelta;

  @override
  int get hashCode => Object.hash(button, axis, jogRate, jogDelta);

  @override
  String toString() =>
      'PendantInputEvent('
      'button: $button, axis: $axis, '
      'jogRate: $jogRate, jogDelta: $jogDelta)';
}

/// Coordinate space for pendant display.
enum PendantCoordinateSpace { machine, workpiece }

/// Data to render on the pendant's LCD display.
///
/// The infrastructure adapter translates this to device-specific display
/// update packets.
@immutable
class PendantDisplayData {
  const PendantDisplayData({
    required this.xCoordinate,
    required this.yCoordinate,
    required this.zCoordinate,
    required this.feedRate,
    required this.spindleSpeed,
    this.coordinateSpace = PendantCoordinateSpace.machine,
  });

  final double xCoordinate;
  final double yCoordinate;
  final double zCoordinate;
  final int feedRate;
  final int spindleSpeed;
  final PendantCoordinateSpace coordinateSpace;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PendantDisplayData &&
          other.xCoordinate == xCoordinate &&
          other.yCoordinate == yCoordinate &&
          other.zCoordinate == zCoordinate &&
          other.feedRate == feedRate &&
          other.spindleSpeed == spindleSpeed &&
          other.coordinateSpace == coordinateSpace;

  @override
  int get hashCode => Object.hash(
    xCoordinate,
    yCoordinate,
    zCoordinate,
    feedRate,
    spindleSpeed,
    coordinateSpace,
  );

  @override
  String toString() =>
      'PendantDisplayData('
      'x: $xCoordinate, y: $yCoordinate, z: $zCoordinate, '
      'feed: $feedRate, spindle: $spindleSpeed, '
      'space: $coordinateSpace)';
}

/// Connection status of a pendant device.
enum PendantConnectionStatus { disconnected, connecting, connected }
