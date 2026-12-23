import 'package:gcode_core/gcode_core.dart';
import 'package:test/test.dart';

void main() {
  group('DoubleTapProtocol', () {
    test('generates two-pass probe sequence', () {
      final protocol = DoubleTapProtocol(
        probeAxis: ProbeAxis.zMinus,
        seekFeedRate: FeedRate.mmPerMin(200),
        touchFeedRate: FeedRate.mmPerMin(20),
        retractDistance: 2.0,
        maxTravel: 25.0,
      );

      final commands = protocol.toGCode();
      expect(commands, isNotEmpty);
      // First pass: fast seek, relative to where the tool stands
      expect(commands[0], startsWith('G21 G91 G38.2'));
      expect(commands[0], contains('F200'));
      // Retract
      expect(commands[1], startsWith('G21 G91 G0'));
      expect(commands[1], contains('Z2'));
      // Second pass: slow touch
      expect(commands[2], startsWith('G21 G91 G38.2'));
      expect(commands[2], contains('F20'));
      // The sequence leaves the controller absolute.
      expect(commands[3], 'G90');
    });

    test('Z-minus probe moves in negative Z', () {
      final protocol = DoubleTapProtocol(
        probeAxis: ProbeAxis.zMinus,
        seekFeedRate: FeedRate.mmPerMin(200),
        touchFeedRate: FeedRate.mmPerMin(20),
        retractDistance: 2.0,
        maxTravel: 25.0,
      );

      final commands = protocol.toGCode();
      // Seek probe should have negative Z travel
      expect(commands[0], contains('Z-25'));
    });

    test('X-plus probe moves in positive X', () {
      final protocol = DoubleTapProtocol(
        probeAxis: ProbeAxis.xPlus,
        seekFeedRate: FeedRate.mmPerMin(200),
        touchFeedRate: FeedRate.mmPerMin(20),
        retractDistance: 2.0,
        maxTravel: 25.0,
      );

      final commands = protocol.toGCode();
      expect(commands[0], contains('X25'));
      // Retract should be in negative X (opposite)
      expect(commands[1], contains('X-2'));
    });

    test('Y-minus probe moves in negative Y', () {
      final protocol = DoubleTapProtocol(
        probeAxis: ProbeAxis.yMinus,
        seekFeedRate: FeedRate.mmPerMin(200),
        touchFeedRate: FeedRate.mmPerMin(20),
        retractDistance: 1.5,
        maxTravel: 15.0,
      );

      final commands = protocol.toGCode();
      expect(commands[0], contains('Y-15'));
    });

    test('segments generate correct geometry', () {
      final protocol = DoubleTapProtocol(
        probeAxis: ProbeAxis.zMinus,
        seekFeedRate: FeedRate.mmPerMin(200),
        touchFeedRate: FeedRate.mmPerMin(20),
        retractDistance: 2.0,
        maxTravel: 25.0,
      );

      final segments = protocol.segments;
      // Seek descent, retract, touch descent
      expect(segments, hasLength(3));
      // Seek: origin to -25mm Z
      expect(segments[0].end.z, -25.0);
      // Retract: back up 2mm from -25 = -23
      expect(segments[1].end.z, -23.0);
      // Touch: from -23, travel -(2+1) = -26
      expect(segments[2].end.z, -26.0);
    });

    test('touch maxTravel equals retractDistance + margin', () {
      final protocol = DoubleTapProtocol(
        probeAxis: ProbeAxis.zMinus,
        seekFeedRate: FeedRate.mmPerMin(200),
        touchFeedRate: FeedRate.mmPerMin(20),
        retractDistance: 2.0,
        maxTravel: 25.0,
      );

      final commands = protocol.toGCode();
      // Touch pass should travel retractDistance + margin (not full maxTravel)
      // The touch pass Z should be -(retractDistance + 1.0) relative
      expect(commands[2], contains('Z-3'));
    });

    test('rejects zero or negative retract distance', () {
      expect(
        () => DoubleTapProtocol(
          probeAxis: ProbeAxis.zMinus,
          seekFeedRate: FeedRate.mmPerMin(200),
          touchFeedRate: FeedRate.mmPerMin(20),
          retractDistance: 0,
          maxTravel: 25.0,
        ),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('rejects zero or negative max travel', () {
      expect(
        () => DoubleTapProtocol(
          probeAxis: ProbeAxis.zMinus,
          seekFeedRate: FeedRate.mmPerMin(200),
          touchFeedRate: FeedRate.mmPerMin(20),
          retractDistance: 2.0,
          maxTravel: 0,
        ),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('rejects retract distance >= max travel', () {
      expect(
        () => DoubleTapProtocol(
          probeAxis: ProbeAxis.zMinus,
          seekFeedRate: FeedRate.mmPerMin(200),
          touchFeedRate: FeedRate.mmPerMin(20),
          retractDistance: 25.0,
          maxTravel: 25.0,
        ),
        throwsA(isA<ArgumentError>()),
      );
    });
  });

  group('ProbeAxis', () {
    test('all six axis directions exist', () {
      expect(ProbeAxis.values, hasLength(6));
      expect(ProbeAxis.xPlus.axisLetter, 'X');
      expect(ProbeAxis.xMinus.axisLetter, 'X');
      expect(ProbeAxis.yPlus.axisLetter, 'Y');
      expect(ProbeAxis.yMinus.axisLetter, 'Y');
      expect(ProbeAxis.zPlus.axisLetter, 'Z');
      expect(ProbeAxis.zMinus.axisLetter, 'Z');
    });

    test('sign is correct', () {
      expect(ProbeAxis.xPlus.sign, 1);
      expect(ProbeAxis.xMinus.sign, -1);
      expect(ProbeAxis.yPlus.sign, 1);
      expect(ProbeAxis.yMinus.sign, -1);
      expect(ProbeAxis.zPlus.sign, 1);
      expect(ProbeAxis.zMinus.sign, -1);
    });
  });
}
