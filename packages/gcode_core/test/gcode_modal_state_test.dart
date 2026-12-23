import 'package:gcode_core/gcode_core.dart';
import 'package:test/test.dart';

void main() {
  group('ModalField', () {
    test('every field has a display name', () {
      expect(
        {for (final field in ModalField.values) field: field.displayName},
        {
          ModalField.motionMode: 'Motion mode',
          ModalField.distanceMode: 'Distance mode',
          ModalField.feedRateMode: 'Feed rate mode',
          ModalField.units: 'Unit mode',
          ModalField.planeSelect: 'Plane selection',
          ModalField.feedRate: 'Feed rate',
          ModalField.spindleSpeed: 'Spindle speed',
          ModalField.toolNumber: 'Tool',
          ModalField.spindleMode: 'Spindle',
          ModalField.coolantMode: 'Coolant',
          ModalField.wcs: 'Work coordinate system',
          ModalField.x: 'X',
          ModalField.y: 'Y',
          ModalField.z: 'Z',
        },
      );
    });
  });

  group('GCodeModalState', () {
    test('default state matches grblHAL power-on defaults', () {
      const state = GCodeModalState();
      expect(state.motionMode, MotionMode.rapid);
      expect(state.distanceMode, DistanceMode.absolute);
      expect(state.feedRateMode, FeedRateMode.unitsPerMinute);
      expect(state.units, UnitMode.millimeters);
      expect(state.planeSelect, PlaneSelect.xy);
      expect(state.feedRate, 0.0);
      expect(state.spindleSpeed, 0.0);
      expect(state.toolNumber, 0);
      expect(state.spindleMode, SpindleMode.off);
      expect(state.coolantMode, CoolantMode.off);
      expect(state.x, 0.0);
      expect(state.y, 0.0);
      expect(state.z, 0.0);
    });

    test('copyWith creates modified copy', () {
      const state = GCodeModalState();
      final modified = state.copyWith(
        motionMode: MotionMode.linear,
        feedRate: 1200.0,
        spindleMode: SpindleMode.clockwise,
        coolantMode: CoolantMode.flood,
        x: 10.0,
        y: 20.0,
        z: -5.0,
      );
      expect(modified.motionMode, MotionMode.linear);
      expect(modified.feedRate, 1200.0);
      expect(modified.spindleMode, SpindleMode.clockwise);
      expect(modified.coolantMode, CoolantMode.flood);
      expect(modified.x, 10.0);
      expect(modified.y, 20.0);
      expect(modified.z, -5.0);
      // Unchanged fields preserved
      expect(modified.distanceMode, DistanceMode.absolute);
      expect(modified.units, UnitMode.millimeters);
    });

    test('value equality', () {
      const a = GCodeModalState();
      const b = GCodeModalState();
      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));

      final c = a.copyWith(motionMode: MotionMode.linear);
      expect(a, isNot(equals(c)));
    });

    test('provenance tracks explicitly set fields', () {
      const state = GCodeModalState();
      // Default state: nothing explicitly set
      expect(state.isExplicitlySet(ModalField.motionMode), isFalse);
      expect(state.isExplicitlySet(ModalField.feedRate), isFalse);
      expect(state.isExplicitlySet(ModalField.spindleMode), isFalse);

      // After copyWith with provenance
      final modified = state.copyWith(
        motionMode: MotionMode.linear,
        setFields: {ModalField.motionMode},
      );
      expect(modified.isExplicitlySet(ModalField.motionMode), isTrue);
      expect(modified.isExplicitlySet(ModalField.feedRate), isFalse);
    });

    test('provenance accumulates across copyWith calls', () {
      const state = GCodeModalState();
      final step1 = state.copyWith(
        feedRate: 1200.0,
        setFields: {ModalField.feedRate},
      );
      final step2 = step1.copyWith(
        spindleMode: SpindleMode.clockwise,
        setFields: {ModalField.spindleMode},
      );
      expect(step2.isExplicitlySet(ModalField.feedRate), isTrue);
      expect(step2.isExplicitlySet(ModalField.spindleMode), isTrue);
      expect(step2.isExplicitlySet(ModalField.coolantMode), isFalse);
    });
  });

  group('MotionMode', () {
    test('fromGCode parses G0-G3', () {
      expect(MotionMode.fromGCode('G0'), MotionMode.rapid);
      expect(MotionMode.fromGCode('G1'), MotionMode.linear);
      expect(MotionMode.fromGCode('G2'), MotionMode.arcCW);
      expect(MotionMode.fromGCode('G3'), MotionMode.arcCCW);
    });

    test('fromGCode parses zero-padded variants', () {
      expect(MotionMode.fromGCode('G00'), MotionMode.rapid);
      expect(MotionMode.fromGCode('G01'), MotionMode.linear);
      expect(MotionMode.fromGCode('G02'), MotionMode.arcCW);
      expect(MotionMode.fromGCode('G03'), MotionMode.arcCCW);
    });

    test('fromGCode returns null for non-motion codes', () {
      expect(MotionMode.fromGCode('G90'), isNull);
      expect(MotionMode.fromGCode('M3'), isNull);
    });
  });

  group('GCodeModalStateTracker', () {
    late GCodeModalStateTracker tracker;

    setUp(() {
      tracker = GCodeModalStateTracker();
    });

    test('initial state is default', () {
      expect(tracker.currentState, const GCodeModalState());
    });

    test('tracks motion mode changes', () {
      tracker.processLine('G1 X10 Y20 F1200');
      expect(tracker.currentState.motionMode, MotionMode.linear);

      tracker.processLine('G0 X0 Y0');
      expect(tracker.currentState.motionMode, MotionMode.rapid);

      tracker.processLine('G2 X10 Y10 I5 J0');
      expect(tracker.currentState.motionMode, MotionMode.arcCW);

      tracker.processLine('G3 X10 Y10 I5 J0');
      expect(tracker.currentState.motionMode, MotionMode.arcCCW);
    });

    test('tracks distance mode', () {
      tracker.processLine('G91');
      expect(tracker.currentState.distanceMode, DistanceMode.incremental);

      tracker.processLine('G90');
      expect(tracker.currentState.distanceMode, DistanceMode.absolute);
    });

    test('tracks units', () {
      tracker.processLine('G20');
      expect(tracker.currentState.units, UnitMode.inches);

      tracker.processLine('G21');
      expect(tracker.currentState.units, UnitMode.millimeters);
    });

    test('tracks plane select', () {
      tracker.processLine('G18');
      expect(tracker.currentState.planeSelect, PlaneSelect.xz);

      tracker.processLine('G19');
      expect(tracker.currentState.planeSelect, PlaneSelect.yz);

      tracker.processLine('G17');
      expect(tracker.currentState.planeSelect, PlaneSelect.xy);
    });

    test('tracks feed rate mode', () {
      tracker.processLine('G93');
      expect(tracker.currentState.feedRateMode, FeedRateMode.inverseTime);

      tracker.processLine('G94');
      expect(tracker.currentState.feedRateMode, FeedRateMode.unitsPerMinute);
    });

    test('tracks feed rate from F word', () {
      tracker.processLine('G1 X10 F1200');
      expect(tracker.currentState.feedRate, 1200.0);

      tracker.processLine('X20');
      // Feed rate persists (modal)
      expect(tracker.currentState.feedRate, 1200.0);

      tracker.processLine('G1 X30 F800');
      expect(tracker.currentState.feedRate, 800.0);
    });

    test('tracks spindle speed from S word', () {
      tracker.processLine('S12000');
      expect(tracker.currentState.spindleSpeed, 12000.0);

      tracker.processLine('M3 S8000');
      expect(tracker.currentState.spindleSpeed, 8000.0);
    });

    test('tracks tool number from T word', () {
      tracker.processLine('T1');
      expect(tracker.currentState.toolNumber, 1);

      tracker.processLine('M6 T3');
      expect(tracker.currentState.toolNumber, 3);
    });

    test('ignores comments', () {
      tracker.processLine('; This is a comment');
      expect(tracker.currentState, const GCodeModalState());
    });

    test('ignores empty lines', () {
      tracker.processLine('');
      expect(tracker.currentState, const GCodeModalState());
    });

    test('handles inline comments', () {
      tracker.processLine('G1 X10 F500 ; move to X10');
      expect(tracker.currentState.motionMode, MotionMode.linear);
      expect(tracker.currentState.feedRate, 500.0);
    });

    test('handles parenthetical comments', () {
      tracker.processLine('G1 X10 (move to X10)');
      expect(tracker.currentState.motionMode, MotionMode.linear);
    });

    test('multiple modal groups on one line', () {
      tracker.processLine('G90 G21 G1 X10 F1200');
      expect(tracker.currentState.distanceMode, DistanceMode.absolute);
      expect(tracker.currentState.units, UnitMode.millimeters);
      expect(tracker.currentState.motionMode, MotionMode.linear);
      expect(tracker.currentState.feedRate, 1200.0);
    });

    test('implied motion mode on bare coordinate lines', () {
      tracker.processLine('G1 X10 F1200');
      expect(tracker.currentState.motionMode, MotionMode.linear);

      // Bare coordinates — motion mode stays G1
      tracker.processLine('X20 Y30');
      expect(tracker.currentState.motionMode, MotionMode.linear);
    });

    test('tracks spindle mode from M3/M4/M5', () {
      tracker.processLine('M3 S12000');
      expect(tracker.currentState.spindleMode, SpindleMode.clockwise);
      expect(tracker.currentState.spindleSpeed, 12000.0);

      tracker.processLine('M4 S8000');
      expect(tracker.currentState.spindleMode, SpindleMode.counterClockwise);

      tracker.processLine('M5');
      expect(tracker.currentState.spindleMode, SpindleMode.off);
    });

    test('tracks coolant mode from M7/M8/M9', () {
      tracker.processLine('M7');
      expect(tracker.currentState.coolantMode, CoolantMode.mist);

      tracker.processLine('M8');
      expect(tracker.currentState.coolantMode, CoolantMode.flood);

      tracker.processLine('M9');
      expect(tracker.currentState.coolantMode, CoolantMode.off);
    });

    test('tracks XYZ position in absolute mode', () {
      tracker.processLine('G90');
      tracker.processLine('G1 X10 Y20 Z-5 F1200');
      expect(tracker.currentState.x, 10.0);
      expect(tracker.currentState.y, 20.0);
      expect(tracker.currentState.z, -5.0);

      tracker.processLine('X30');
      expect(tracker.currentState.x, 30.0);
      expect(tracker.currentState.y, 20.0); // unchanged
      expect(tracker.currentState.z, -5.0); // unchanged
    });

    test('tracks XYZ position in incremental mode', () {
      tracker.processLine('G90');
      tracker.processLine('G1 X10 Y20 Z0 F1200');
      tracker.processLine('G91');
      tracker.processLine('X5 Y-3 Z-2');
      expect(tracker.currentState.x, 15.0);
      expect(tracker.currentState.y, 17.0);
      expect(tracker.currentState.z, -2.0);

      tracker.processLine('X5');
      expect(tracker.currentState.x, 20.0);
      expect(tracker.currentState.y, 17.0);
      expect(tracker.currentState.z, -2.0);
    });

    test('tracks provenance of explicitly set fields', () {
      tracker.processLine('G1 X10 F1200');
      final state = tracker.currentState;
      expect(state.isExplicitlySet(ModalField.motionMode), isTrue);
      expect(state.isExplicitlySet(ModalField.feedRate), isTrue);
      expect(state.isExplicitlySet(ModalField.x), isTrue);
      // Not set on this line but never explicitly set
      expect(state.isExplicitlySet(ModalField.distanceMode), isFalse);
      expect(state.isExplicitlySet(ModalField.spindleMode), isFalse);
    });

    test('provenance accumulates across lines', () {
      tracker.processLine('G90');
      expect(
        tracker.currentState.isExplicitlySet(ModalField.distanceMode),
        isTrue,
      );
      expect(
        tracker.currentState.isExplicitlySet(ModalField.feedRate),
        isFalse,
      );

      tracker.processLine('G1 F1200');
      expect(
        tracker.currentState.isExplicitlySet(ModalField.distanceMode),
        isTrue,
      );
      expect(tracker.currentState.isExplicitlySet(ModalField.feedRate), isTrue);
    });

    test('reset returns to defaults', () {
      tracker.processLine('G1 X10 F1200');
      tracker.reset();
      expect(tracker.currentState, const GCodeModalState());
    });
  });

  group('GCodeModalStateTracker.buildSnapshots', () {
    test('produces one snapshot per line', () {
      final lines = ['G21', 'G90', 'G1 X10 F1200', 'X20 Y30', 'G0 Z5'];

      final snapshots = GCodeModalStateTracker.buildSnapshots(lines);
      expect(snapshots, hasLength(5));
    });

    test('each snapshot reflects cumulative state', () {
      final lines = ['G1 F1200', 'X10', 'G0 Z5'];

      final snapshots = GCodeModalStateTracker.buildSnapshots(lines);

      // After G1 F1200
      expect(snapshots[0].motionMode, MotionMode.linear);
      expect(snapshots[0].feedRate, 1200.0);

      // After X10 (G1 still active)
      expect(snapshots[1].motionMode, MotionMode.linear);
      expect(snapshots[1].feedRate, 1200.0);

      // After G0 Z5
      expect(snapshots[2].motionMode, MotionMode.rapid);
      expect(snapshots[2].feedRate, 1200.0); // F persists
    });

    test('empty lines produce unchanged snapshots', () {
      final lines = ['G1 F1200', '', '; comment', 'X10'];

      final snapshots = GCodeModalStateTracker.buildSnapshots(lines);
      expect(snapshots, hasLength(4));
      // Empty and comment lines get same state as previous
      expect(snapshots[1], equals(snapshots[0]));
      expect(snapshots[2], equals(snapshots[0]));
    });

    test('snapshots track spindle, coolant, and position', () {
      final lines = [
        'G90 G21',
        'M3 S12000',
        'M8',
        'G1 X10 Y20 Z-5 F1200',
        'X30 Y40',
        'M5',
        'M9',
      ];
      final snapshots = GCodeModalStateTracker.buildSnapshots(lines);
      expect(snapshots, hasLength(7));

      // After M3 S12000
      expect(snapshots[1].spindleMode, SpindleMode.clockwise);
      expect(snapshots[1].spindleSpeed, 12000.0);

      // After M8
      expect(snapshots[2].coolantMode, CoolantMode.flood);

      // After G1 X10 Y20 Z-5 F1200
      expect(snapshots[3].x, 10.0);
      expect(snapshots[3].y, 20.0);
      expect(snapshots[3].z, -5.0);

      // After X30 Y40
      expect(snapshots[4].x, 30.0);
      expect(snapshots[4].y, 40.0);
      expect(snapshots[4].z, -5.0); // Z unchanged

      // After M5
      expect(snapshots[5].spindleMode, SpindleMode.off);

      // After M9
      expect(snapshots[6].coolantMode, CoolantMode.off);
    });

    test('snapshots track provenance across lines', () {
      final lines = ['G90', 'G1 X10 F1200', 'M3 S12000'];
      final snapshots = GCodeModalStateTracker.buildSnapshots(lines);

      // After G90 — only distanceMode explicitly set
      expect(snapshots[0].isExplicitlySet(ModalField.distanceMode), isTrue);
      expect(snapshots[0].isExplicitlySet(ModalField.feedRate), isFalse);

      // After G1 X10 F1200 — motionMode, feedRate, x explicitly set
      expect(snapshots[1].isExplicitlySet(ModalField.motionMode), isTrue);
      expect(snapshots[1].isExplicitlySet(ModalField.feedRate), isTrue);
      expect(snapshots[1].isExplicitlySet(ModalField.x), isTrue);

      // After M3 S12000 — spindleMode and spindleSpeed added
      expect(snapshots[2].isExplicitlySet(ModalField.spindleMode), isTrue);
      expect(snapshots[2].isExplicitlySet(ModalField.spindleSpeed), isTrue);
      // Previous fields still marked as set
      expect(snapshots[2].isExplicitlySet(ModalField.feedRate), isTrue);
    });
  });

  group('CoolantMode', () {
    test('fromMCode parses M7/M8/M9', () {
      expect(CoolantMode.fromMCode('M7'), CoolantMode.mist);
      expect(CoolantMode.fromMCode('M8'), CoolantMode.flood);
      expect(CoolantMode.fromMCode('M9'), CoolantMode.off);
    });

    test('fromMCode returns null for non-coolant codes', () {
      expect(CoolantMode.fromMCode('M3'), isNull);
      expect(CoolantMode.fromMCode('G90'), isNull);
    });
  });

  group('SpindleMode', () {
    test('fromMCode parses M3/M4/M5', () {
      expect(SpindleMode.fromMCode('M3'), SpindleMode.clockwise);
      expect(SpindleMode.fromMCode('M4'), SpindleMode.counterClockwise);
      expect(SpindleMode.fromMCode('M5'), SpindleMode.off);
    });

    test('fromMCode returns null for non-spindle codes', () {
      expect(SpindleMode.fromMCode('M7'), isNull);
      expect(SpindleMode.fromMCode('G90'), isNull);
    });
  });
}
