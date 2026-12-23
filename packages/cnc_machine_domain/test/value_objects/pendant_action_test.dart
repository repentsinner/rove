import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:test/test.dart';

void main() {
  group('PendantButtonAction', () {
    test('values cover all expected CNC operations', () {
      // Every physical pendant button maps to a domain action.
      expect(
        PendantButtonAction.values,
        containsAll([
          PendantButtonAction.none,
          PendantButtonAction.reset,
          PendantButtonAction.stop,
          PendantButtonAction.startPause,
          PendantButtonAction.feedPlus,
          PendantButtonAction.feedMinus,
          PendantButtonAction.spindlePlus,
          PendantButtonAction.spindleMinus,
          PendantButtonAction.machineHome,
          PendantButtonAction.safeZ,
          PendantButtonAction.workHome,
          PendantButtonAction.spindleToggle,
          PendantButtonAction.functionModifier,
          PendantButtonAction.probeZ,
          PendantButtonAction.modeContinuous,
          PendantButtonAction.modeStep,
          PendantButtonAction.macro1,
          PendantButtonAction.macro2,
          PendantButtonAction.macro3,
          PendantButtonAction.macro4,
          PendantButtonAction.macro5,
          PendantButtonAction.macro6,
          PendantButtonAction.macro7,
          PendantButtonAction.macro8,
          PendantButtonAction.macro9,
          PendantButtonAction.macro10,
        ]),
      );
    });
  });

  group('PendantJogAxis', () {
    test('values cover XYZ plus off', () {
      expect(
        PendantJogAxis.values,
        containsAll([
          PendantJogAxis.off,
          PendantJogAxis.x,
          PendantJogAxis.y,
          PendantJogAxis.z,
        ]),
      );
    });
  });

  group('PendantJogRate', () {
    test('stores step size and continuous percentage', () {
      const rate = PendantJogRate(stepSizeInches: 0.001, continuousPercent: 2);
      expect(rate.stepSizeInches, 0.001);
      expect(rate.continuousPercent, 2);
    });

    test('lead mode has null step size and percent', () {
      const rate = PendantJogRate(
        stepSizeInches: null,
        continuousPercent: null,
      );
      expect(rate.stepSizeInches, isNull);
      expect(rate.continuousPercent, isNull);
    });

    test('equality by value', () {
      const a = PendantJogRate(stepSizeInches: 0.01, continuousPercent: 5);
      const b = PendantJogRate(stepSizeInches: 0.01, continuousPercent: 5);
      const c = PendantJogRate(stepSizeInches: 0.1, continuousPercent: 10);
      expect(a, equals(b));
      expect(a, isNot(equals(c)));
      expect(a.hashCode, equals(b.hashCode));
    });
  });

  group('PendantInputEvent', () {
    test('stores button, axis, jog rate, and delta', () {
      const event = PendantInputEvent(
        button: PendantButtonAction.startPause,
        axis: PendantJogAxis.x,
        jogRate: PendantJogRate(stepSizeInches: 0.01, continuousPercent: 5),
        jogDelta: 3,
      );
      expect(event.button, PendantButtonAction.startPause);
      expect(event.axis, PendantJogAxis.x);
      expect(event.jogRate.stepSizeInches, 0.01);
      expect(event.jogDelta, 3);
    });

    test('equality by value', () {
      const rate = PendantJogRate(stepSizeInches: 0.1, continuousPercent: 10);
      const a = PendantInputEvent(
        button: PendantButtonAction.none,
        axis: PendantJogAxis.z,
        jogRate: rate,
        jogDelta: -5,
      );
      const b = PendantInputEvent(
        button: PendantButtonAction.none,
        axis: PendantJogAxis.z,
        jogRate: rate,
        jogDelta: -5,
      );
      const c = PendantInputEvent(
        button: PendantButtonAction.reset,
        axis: PendantJogAxis.z,
        jogRate: rate,
        jogDelta: -5,
      );
      expect(a, equals(b));
      expect(a, isNot(equals(c)));
      expect(a.hashCode, equals(b.hashCode));
    });
  });

  group('PendantDisplayData', () {
    test('stores coordinates, feed, spindle, and coordinate space', () {
      const data = PendantDisplayData(
        xCoordinate: 10.5,
        yCoordinate: -3.2,
        zCoordinate: 0.0,
        feedRate: 1500,
        spindleSpeed: 24000,
        coordinateSpace: PendantCoordinateSpace.workpiece,
      );
      expect(data.xCoordinate, 10.5);
      expect(data.yCoordinate, -3.2);
      expect(data.zCoordinate, 0.0);
      expect(data.feedRate, 1500);
      expect(data.spindleSpeed, 24000);
      expect(data.coordinateSpace, PendantCoordinateSpace.workpiece);
    });

    test('defaults to machine coordinate space', () {
      const data = PendantDisplayData(
        xCoordinate: 0,
        yCoordinate: 0,
        zCoordinate: 0,
        feedRate: 0,
        spindleSpeed: 0,
      );
      expect(data.coordinateSpace, PendantCoordinateSpace.machine);
    });

    test('equality by value', () {
      const a = PendantDisplayData(
        xCoordinate: 1,
        yCoordinate: 2,
        zCoordinate: 3,
        feedRate: 100,
        spindleSpeed: 200,
      );
      const b = PendantDisplayData(
        xCoordinate: 1,
        yCoordinate: 2,
        zCoordinate: 3,
        feedRate: 100,
        spindleSpeed: 200,
      );
      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
    });
  });

  group('PendantConnectionStatus', () {
    test('covers disconnected, connecting, connected', () {
      expect(
        PendantConnectionStatus.values,
        containsAll([
          PendantConnectionStatus.disconnected,
          PendantConnectionStatus.connecting,
          PendantConnectionStatus.connected,
        ]),
      );
    });
  });
}
