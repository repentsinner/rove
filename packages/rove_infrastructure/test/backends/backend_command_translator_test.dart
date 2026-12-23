import 'dart:convert';

import 'package:cnc_machine_domain/backend_seam.dart';
import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:rove_backend_grblhal/src/grblhal_command_translator.dart';
import 'package:rove_backend_linuxcnc/src/linuxcnc_command_translator.dart';
import 'package:rove_domain/rove_domain.dart';

String _grblText(BackendWireCommand? wire) => (wire! as TextWireCommand).text;

/// A millimetre-configured LinuxCNC machine that has reported its units.
const _millimetreMachine = TranslationContext(millimetresPerMachineUnit: 1.0);

Map<String, Object?> _jogFrame(BackendWireCommand? wire) =>
    jsonDecode((wire! as TextWireCommand).text) as Map<String, Object?>;

void main() {
  group(
    'GrblCommandTranslator implements BackendCommandTranslator (§spec:backend-seam)',
    () {
      const translator = GrblCommandTranslator();

      test('realtime command translates to a binary wire frame', () {
        final wire = translator.translate(const StatusRequestCommand());

        expect(wire, isA<BinaryWireCommand>());
        // grblHAL preferred realtime status request (0x80).
        expect((wire! as BinaryWireCommand).bytes, [0x80]);
      });

      test('buffered command translates to a text wire frame', () {
        final wire = translator.translate(const HomingCommand());

        expect(wire, isA<TextWireCommand>());
        expect((wire! as TextWireCommand).text, contains(r'$H'));
      });
    },
  );

  // Golden `$J=` lines (§spec:jogging). Each names G21 because grblHAL
  // runs a jog in the parser's current units unless the line names its
  // own, and the jog distance and rate are in millimetres.
  group('GrblCommandTranslator jog wire output (§spec:jogging)', () {
    const translator = GrblCommandTranslator();

    test(r'discrete jog: $J=G21G91{AXIS}{dist:1dp}F{rate:1dp}', () {
      final wire = translator.translate(
        DiscreteJogCommand(
          axis: Axis.x,
          distance: 10,
          feedRate: FeedRate.mmPerMin(1000),
        ),
      );

      expect(_grblText(wire), r'$J=G21G91X10.0F1000.0');
    });

    test('discrete jog: negative distance on Z', () {
      final wire = translator.translate(
        DiscreteJogCommand(
          axis: Axis.z,
          distance: -1.5,
          feedRate: FeedRate.mmPerMin(250),
        ),
      );

      expect(_grblText(wire), r'$J=G21G91Z-1.5F250.0');
    });

    test('continuous jog: multi-axis, 4dp distances, 1dp feed', () {
      final wire = translator.translate(
        const ContinuousJogCommand(
          xDistance: 12.3456,
          yDistance: -7.5,
          zDistance: 3,
          feedRate: 1500,
        ),
      );

      expect(_grblText(wire), r'$J=G21G91X12.3456Y-7.5000Z3.0000F1500.0');
    });

    test('continuous jog: sub-threshold and null axes are omitted', () {
      final wire = translator.translate(
        const ContinuousJogCommand(
          xDistance: 5,
          yDistance: 0.00001, // below 0.0001 threshold → omitted
          feedRate: 800,
        ),
      );

      expect(_grblText(wire), r'$J=G21G91X5.0000F800.0');
    });
  });

  // Golden work-offset lines (§spec:work-coordinate-control).
  /// @spec §spec:grblhal-message-routing — a line that commands motion or
  /// a state change is sent at once or refused; a query may wait
  group('GrblCommandTranslator line admission', () {
    const translator = GrblCommandTranslator();

    LineAdmission admissionOf(MachineCommand command) =>
        (translator.translate(command)! as TextWireCommand).admission;

    test('a jog, a homing cycle, and an unlock are sent now or never', () {
      expect(
        [
          DiscreteJogCommand(
            axis: Axis.x,
            distance: 1,
            feedRate: FeedRate.mmPerMin(100),
          ),
          const ContinuousJogCommand(xDistance: 1, yDistance: 0, feedRate: 100),
          const HomingCommand(),
          const UnlockCommand(),
        ].map(admissionOf),
        everyElement(LineAdmission.nowOrNever),
      );
    });

    test('the same commands typed in the console are sent now or never', () {
      expect(
        [
          r'$J=G91X10F100',
          r'$j=G91X10F100',
          r' $H',
          r'$HX',
          r'$X',
        ].map((line) => admissionOf(SystemCommand(line))),
        everyElement(LineAdmission.nowOrNever),
      );
    });

    test('a query, a setting, and any other console line may wait', () {
      expect(
        [
          const ParserStateRequestCommand(),
          const SettingsRequestCommand(),
          const SettingUpdateCommand(settingNumber: 10, value: '511'),
          const SystemCommand(r'$pinstate'),
          const SystemCommand('G0 X1'),
        ].map(admissionOf),
        everyElement(LineAdmission.mayWait),
      );
    });
  });

  /// @spec §spec:grblhal-message-routing — a real-time command is never
  /// held, typed or not
  group('GrblCommandTranslator real-time characters typed in the console', () {
    const translator = GrblCommandTranslator();

    for (final (typed, byte) in [('?', 0x80), ('!', 0x21), ('~', 0x7E)]) {
      test('"$typed" goes out as its real-time byte', () {
        final wire = translator.translate(SystemCommand(' $typed '));

        expect((wire! as BinaryWireCommand).bytes, [byte]);
      });
    }

    test('a line that only contains one stays a line', () {
      expect(
        translator.translate(const SystemCommand('G4 P1 ~')),
        isA<TextWireCommand>(),
      );
    });
  });

  group('GrblCommandTranslator work-offset wire output is byte-identical '
      '(§spec:work-coordinate-control)', () {
    const translator = GrblCommandTranslator();

    test('set work zero X only: G10 L20 P1 X0 (G54)', () {
      final wire = translator.translate(
        SetWorkZeroCommand(axes: {Axis.x}, wcs: WorkCoordinateSystem.g54),
      );

      expect(_grblText(wire), 'G10 L20 P1 X0');
    });

    test('set work zero Y only: G10 L20 P1 Y0', () {
      final wire = translator.translate(
        SetWorkZeroCommand(axes: {Axis.y}, wcs: WorkCoordinateSystem.g54),
      );

      expect(_grblText(wire), 'G10 L20 P1 Y0');
    });

    test('set work zero Z only: G10 L20 P1 Z0', () {
      final wire = translator.translate(
        SetWorkZeroCommand(axes: {Axis.z}, wcs: WorkCoordinateSystem.g54),
      );

      expect(_grblText(wire), 'G10 L20 P1 Z0');
    });

    test('set work zero XYZ: G10 L20 P1 X0 Y0 Z0', () {
      final wire = translator.translate(
        SetWorkZeroCommand(
          axes: {Axis.x, Axis.y, Axis.z},
          wcs: WorkCoordinateSystem.g54,
        ),
      );

      expect(_grblText(wire), 'G10 L20 P1 X0 Y0 Z0');
    });

    test('axes emit in canonical X→Y→Z order regardless of set order', () {
      final wire = translator.translate(
        SetWorkZeroCommand(
          axes: {Axis.z, Axis.x},
          wcs: WorkCoordinateSystem.g54,
        ),
      );

      expect(_grblText(wire), 'G10 L20 P1 X0 Z0');
    });

    test('non-G54 WCS carries the P parameter (G55 → P2)', () {
      final wire = translator.translate(
        SetWorkZeroCommand(axes: {Axis.x}, wcs: WorkCoordinateSystem.g55),
      );

      expect(_grblText(wire), 'G10 L20 P2 X0');
    });

    // grblHAL takes P1 to P9 and stores P{n} in system n - 1 (`gcode.c`,
    // G10 L2/L20), so G59.3 is P9.
    test('an extended WCS carries its P parameter (G59.3 → P9)', () {
      final wire = translator.translate(
        SetWorkZeroCommand(
          axes: {Axis.x},
          wcs: const WorkCoordinateSystem(systemNumber: 8),
        ),
      );

      expect(_grblText(wire), 'G10 L20 P9 X0');
    });

    test('select WCS emits the extended word (G59.1)', () {
      final wire = translator.translate(
        const SelectWorkCoordinateSystemCommand(
          WorkCoordinateSystem(systemNumber: 6),
        ),
      );

      expect(_grblText(wire), 'G59.1');
    });

    test('select WCS emits the modal G-code (G55)', () {
      final wire = translator.translate(
        const SelectWorkCoordinateSystemCommand(WorkCoordinateSystem.g55),
      );

      expect(_grblText(wire), 'G55');
    });

    test('select WCS G54', () {
      final wire = translator.translate(
        const SelectWorkCoordinateSystemCommand(WorkCoordinateSystem.g54),
      );

      expect(_grblText(wire), 'G54');
    });
  });

  // Work-offset MDI mapping (§spec:work-coordinate-control): the typed
  // work-zero / WCS commands route the same RS274 G-code through LinuxCNC's
  // MDI interpreter via the bridge `mdi` frame.
  group('LinuxCncCommandTranslator work-offset MDI translation '
      '(§spec:work-coordinate-control)', () {
    const translator = LinuxCncCommandTranslator();

    test('SetWorkZeroCommand maps to an mdi frame carrying the G-code', () {
      final frame = _jogFrame(
        translator.translate(
          SetWorkZeroCommand(
            axes: {Axis.x, Axis.y, Axis.z},
            wcs: WorkCoordinateSystem.g54,
          ),
        ),
      );

      expect(frame['name'], 'mdi');
      final args = frame['args']! as Map<String, Object?>;
      expect(args['command'], 'G10 L20 P1 X0 Y0 Z0');
    });

    test('SetWorkZeroCommand on G55 carries the P parameter', () {
      final frame = _jogFrame(
        translator.translate(
          SetWorkZeroCommand(axes: {Axis.z}, wcs: WorkCoordinateSystem.g55),
        ),
      );

      final args = frame['args']! as Map<String, Object?>;
      expect(args['command'], 'G10 L20 P2 Z0');
    });

    test('sends a G-code line the app generates as written', () {
      final frame = _jogFrame(
        translator.translate(const SystemCommand('G21 G53 G0 Z-5')),
      );

      expect(frame['name'], 'mdi');
      expect((frame['args']! as Map)['command'], 'G21 G53 G0 Z-5');
    });

    test('names G21 once on every line a motion plan generates', () {
      // The interpreter refuses a second word from the units modal group,
      // so a line carrying G21 twice is rejected whole.
      final plans = <MotionPlan>[
        ClearanceRoute.between(
          Point.xyz(-10.0, -10.0, -20.0),
          Point.xyz(-100.0, -50.0, -30.0),
        ),
        ProbeApproach(
          probeTarget: Point.xyz(-100.0, -50.0, -40.0),
          standoffDistance: 5.0,
          approachFeedRate: FeedRate.mmPerMin(300),
          clearanceHeight: -5.0,
        ),
      ];

      for (final plan in plans) {
        final lines = plan.toGCode();
        expect(lines, isNotEmpty);
        for (final line in lines) {
          final frame = _jogFrame(translator.translate(SystemCommand(line)));
          final sent = (frame['args']! as Map)['command']! as String;
          expect(
            RegExp(r'\bG21\b').allMatches(sent),
            hasLength(1),
            reason: sent,
          );
        }
      }
    });

    test('SelectWorkCoordinateSystemCommand maps to an mdi frame', () {
      final frame = _jogFrame(
        translator.translate(
          const SelectWorkCoordinateSystemCommand(WorkCoordinateSystem.g56),
        ),
      );

      expect(frame['name'], 'mdi');
      final args = frame['args']! as Map<String, Object?>;
      expect(args['command'], 'G56');
    });
  });

  group('LinuxCncCommandTranslator implements BackendCommandTranslator '
      '(§spec:backend-seam)', () {
    const translator = LinuxCncCommandTranslator();

    test('status request translates to a text bridge frame', () {
      final wire = translator.translate(const StatusRequestCommand());

      expect(wire, isA<TextWireCommand>());
      expect((wire! as TextWireCommand).text, contains('"status"'));
    });

    test('status request carries the pinned HAL names for sampling '
        '(§spec:live-introspection)', () {
      final wire = translator.translate(
        const StatusRequestCommand(
          pinnedHalNames: ['joint.0.pos-fb', 'spindle-speed'],
        ),
      );

      final text = (wire! as TextWireCommand).text;
      expect(text, contains('joint.0.pos-fb'));
      expect(text, contains('spindle-speed'));
    });

    test('untranslated command returns null (control parity deferred, '
        '§spec:deferred-scope)', () {
      expect(translator.translate(const UnlockCommand()), isNull);
    });
  });

  // Native LinuxCNC jog mapping (§spec:linuxcnc-jog-control): typed jog → bridge jog frames,
  // mm/min → machine-units/sec, velocity sign carries direction.
  group(
    'LinuxCncCommandTranslator jog translation (§spec:linuxcnc-jog-control)',
    () {
      const translator = LinuxCncCommandTranslator();
      BackendWireCommand? mmTranslate(MachineCommand command) =>
          translator.translate(command, _millimetreMachine);

      test(
        'discrete jog maps to a JOG_INCREMENT frame, mm/min → units/sec',
        () {
          final frame = _jogFrame(
            mmTranslate(
              DiscreteJogCommand(
                axis: Axis.x,
                distance: 1.5,
                feedRate: FeedRate.mmPerMin(1200),
              ),
            ),
          );

          expect(frame['name'], 'jog');
          final args = frame['args']! as Map<String, Object?>;
          expect(args['mode'], 'increment');
          final axes = args['axes']! as List<Object?>;
          expect(axes, hasLength(1));
          final axis = axes.single! as Map<String, Object?>;
          expect(axis['index'], 0); // X
          expect(axis['velocity'], 20.0); // 1200 mm/min ÷ 60
          expect(axis['increment'], 1.5);
        },
      );

      test('discrete jog: negative distance → negative velocity', () {
        final frame = _jogFrame(
          mmTranslate(
            DiscreteJogCommand(
              axis: Axis.z,
              distance: -2,
              feedRate: FeedRate.mmPerMin(600),
            ),
          ),
        );

        final args = frame['args']! as Map<String, Object?>;
        final axis = (args['axes']! as List<Object?>).single! as Map;
        expect(axis['index'], 2); // Z
        expect(axis['velocity'], -10.0); // direction from sign
        expect(axis['increment'], 2.0); // magnitude only
      });

      test('continuous jog: one signed-velocity entry per non-zero axis', () {
        final frame = _jogFrame(
          mmTranslate(
            const ContinuousJogCommand(
              xDistance: 5,
              yDistance: -3,
              feedRate: 1800,
            ),
          ),
        );

        final args = frame['args']! as Map<String, Object?>;
        expect(args['mode'], 'continuous');
        final axes = (args['axes']! as List<Object?>)
            .cast<Map<String, Object?>>();
        expect(axes, hasLength(2));
        expect(axes[0], {'index': 0, 'velocity': 30.0}); // +X
        expect(axes[1], {'index': 1, 'velocity': -30.0}); // -Y
      });

      test('continuous jog: sub-threshold and absent axes are omitted', () {
        final frame = _jogFrame(
          mmTranslate(
            const ContinuousJogCommand(
              xDistance: 0.00001, // below threshold
              yDistance: 0,
              feedRate: 600,
            ),
          ),
        );

        final args = frame['args']! as Map<String, Object?>;
        expect(args['axes'], isEmpty);
      });

      test('cancel maps to a JOG_STOP frame for all linear axes', () {
        final frame = _jogFrame(mmTranslate(const JogCancelCommand()));

        final args = frame['args']! as Map<String, Object?>;
        expect(args['mode'], 'stop');
        final axes = (args['axes']! as List<Object?>)
            .cast<Map<String, Object?>>();
        expect(axes.map((a) => a['index']), [0, 1, 2]);
      });

      test('jogs an inch machine in inches', () {
        const inch = TranslationContext(millimetresPerMachineUnit: 25.4);
        final discrete = _jogFrame(
          translator.translate(
            DiscreteJogCommand(
              axis: Axis.x,
              distance: 25.4,
              feedRate: FeedRate.mmPerMin(1524),
            ),
            inch,
          ),
        );
        final axis =
            ((discrete['args']! as Map)['axes']! as List).single! as Map;
        expect(axis['velocity'] as double, closeTo(1.0, 1e-12));
        expect(axis['increment'] as double, closeTo(1.0, 1e-12));

        final continuous = _jogFrame(
          translator.translate(
            const ContinuousJogCommand(
              xDistance: 0,
              yDistance: -5,
              feedRate: 1524,
            ),
            inch,
          ),
        );
        final yAxis =
            ((continuous['args']! as Map)['axes']! as List).single! as Map;
        expect(yAxis['velocity'] as double, closeTo(-1.0, 1e-12));
      });

      test('refuses a jog before the controller reports its units', () {
        expect(
          translator.translate(
            DiscreteJogCommand(
              axis: Axis.x,
              distance: 1,
              feedRate: FeedRate.mmPerMin(600),
            ),
          ),
          isNull,
        );
        expect(
          translator.translate(
            const ContinuousJogCommand(
              xDistance: 1,
              yDistance: 0,
              feedRate: 600,
            ),
          ),
          isNull,
        );
        // Stopping carries no length, so it never waits on the units.
        expect(translator.translate(const JogCancelCommand()), isNotNull);
      });
    },
  );

  // Home-All (§spec:linuxcnc-jog-control): the typed HomingCommand maps to the bridge `home`
  // frame with joint -1 (all joints), replacing the leaked `$H` string
  // (§spec:residual-grblhal-leakage). The sim homes all joints with NO_FORCE_HOMING.
  group(
    'LinuxCncCommandTranslator Home-All translation (§spec:linuxcnc-jog-control)',
    () {
      const translator = LinuxCncCommandTranslator();

      test('HomingCommand maps to a home frame for all joints (joint -1)', () {
        final wire = translator.translate(const HomingCommand());

        expect(wire, isA<TextWireCommand>());
        final frame = _jogFrame(wire);
        expect(frame['name'], 'home');
        expect(frame['args'], {'joint': -1});
      });

      // @spec §spec:homing — an attempt's home carries a key the bridge
      // echoes on its completion answer.
      test('an attempt keys its home frame, one key per attempt', () {
        String? keyOf(int? attempt) =>
            _jogFrame(
                  translator.translate(HomingCommand(attempt: attempt)),
                )['request_id']
                as String?;

        expect(keyOf(1), isNotEmpty);
        expect(keyOf(1), isNot(keyOf(2)));
        expect(keyOf(null), isNull);
      });
    },
  );

  // Machine-power (§spec:machine-enable-power-control): the three typed power commands map to the
  // bridge's existing estop_reset / machine_on / machine_off command
  // frames. No SystemCommand passthrough; grbl leaves them unsupported.
  group(
    'LinuxCncCommandTranslator machine-power translation (§spec:machine-enable-power-control)',
    () {
      const translator = LinuxCncCommandTranslator();

      test('EStopResetCommand maps to an estop_reset frame', () {
        final wire = translator.translate(const EStopResetCommand());

        expect(wire, isA<TextWireCommand>());
        expect(_jogFrame(wire)['name'], 'estop_reset');
      });

      test('MachineOnCommand maps to a machine_on frame', () {
        final wire = translator.translate(const MachineOnCommand());

        expect(wire, isA<TextWireCommand>());
        expect(_jogFrame(wire)['name'], 'machine_on');
      });

      test('MachineOffCommand maps to a machine_off frame', () {
        final wire = translator.translate(const MachineOffCommand());

        expect(wire, isA<TextWireCommand>());
        expect(_jogFrame(wire)['name'], 'machine_off');
      });
    },
  );

  // Program execution (§spec:linuxcnc-program-execution): LinuxCNC's controller-owns-and-paces model
  // maps the typed program commands to the bridge's program_open / auto /
  // abort frames. The bridge opens a resident file and the interpreter
  // paces itself; Rove observes (§spec:linuxcnc-program-execution).
  group(
    'LinuxCncCommandTranslator program translation (§spec:linuxcnc-program-execution)',
    () {
      const translator = LinuxCncCommandTranslator();

      test('ProgramOpenCommand maps to a program_open frame with the path', () {
        final frame = _jogFrame(
          translator.translate(const ProgramOpenCommand('/var/rove/job.ngc')),
        );

        expect(frame['name'], 'program_open');
        final args = frame['args']! as Map<String, Object?>;
        expect(args['path'], '/var/rove/job.ngc');
      });

      test('ProgramRunCommand from the top maps to an auto run frame', () {
        final frame = _jogFrame(
          translator.translate(const ProgramRunCommand()),
        );

        expect(frame['name'], 'auto');
        final args = frame['args']! as Map<String, Object?>;
        expect(args['mode'], 'run');
        // No line key when running from the top.
        expect(args.containsKey('line'), isFalse);
      });

      test('ProgramRunCommand from a line carries the 1-based line', () {
        final frame = _jogFrame(
          translator.translate(const ProgramRunCommand(fromLine: 42)),
        );

        final args = frame['args']! as Map<String, Object?>;
        expect(args['mode'], 'run');
        expect(args['line'], 42);
      });

      test('ProgramPauseCommand maps to an auto pause frame', () {
        final frame = _jogFrame(
          translator.translate(const ProgramPauseCommand()),
        );

        expect(frame['name'], 'auto');
        expect((frame['args']! as Map)['mode'], 'pause');
      });

      test('ProgramResumeCommand maps to an auto resume frame', () {
        final frame = _jogFrame(
          translator.translate(const ProgramResumeCommand()),
        );

        expect(frame['name'], 'auto');
        expect((frame['args']! as Map)['mode'], 'resume');
      });

      test('ProgramStopCommand maps to an abort frame', () {
        final frame = _jogFrame(
          translator.translate(const ProgramStopCommand()),
        );

        expect(frame['name'], 'abort');
      });

      test('InterpreterResetCommand maps to an abort frame', () {
        final frame = _jogFrame(
          translator.translate(const InterpreterResetCommand()),
        );

        expect(frame['name'], 'abort');
      });
    },
  );

  // Program pause/resume/stop have grbl realtime equivalents — the existing
  // hold/cycle-start/soft-reset controls — so they translate; open, run,
  // and interpreter-reset have no grbl analogue (grbl streams its program)
  // and are unsupported by omission (§spec:linuxcnc-program-execution).
  group(
    'GrblCommandTranslator program translation (§spec:linuxcnc-program-execution)',
    () {
      const translator = GrblCommandTranslator();

      test('ProgramPauseCommand maps to the realtime feed-hold byte', () {
        final wire = translator.translate(const ProgramPauseCommand());

        expect(wire, isA<BinaryWireCommand>());
        // grblHAL realtime feed hold (0x21 '!').
        expect((wire! as BinaryWireCommand).bytes, [0x21]);
      });

      test('ProgramResumeCommand maps to the realtime cycle-start byte', () {
        final wire = translator.translate(const ProgramResumeCommand());

        expect(wire, isA<BinaryWireCommand>());
        // grblHAL realtime cycle start (0x7e '~').
        expect((wire! as BinaryWireCommand).bytes, [0x7e]);
      });

      test('ProgramStopCommand maps to the realtime soft-reset byte', () {
        final wire = translator.translate(const ProgramStopCommand());

        expect(wire, isA<BinaryWireCommand>());
        // grblHAL realtime soft reset (0x18).
        expect((wire! as BinaryWireCommand).bytes, [0x18]);
      });

      test('ProgramOpenCommand has no grbl wire form (grbl streams)', () {
        expect(
          translator.translate(const ProgramOpenCommand('/x.ngc')),
          isNull,
        );
      });

      test('ProgramRunCommand has no grbl wire form (grbl streams)', () {
        expect(translator.translate(const ProgramRunCommand()), isNull);
      });

      test('InterpreterResetCommand has no grbl wire form', () {
        expect(translator.translate(const InterpreterResetCommand()), isNull);
      });
    },
  );

  // grbl has no separate machine-power state, so it advertises no power
  // capability and the commands are never dispatched to it. The
  // translator leaves them unsupported by omission (§spec:machine-enable-power-control).
  group(
    'GrblCommandTranslator leaves machine-power unsupported (§spec:machine-enable-power-control)',
    () {
      const translator = GrblCommandTranslator();

      test('EStopResetCommand has no grbl wire form', () {
        expect(translator.translate(const EStopResetCommand()), isNull);
      });

      test('MachineOnCommand has no grbl wire form', () {
        expect(translator.translate(const MachineOnCommand()), isNull);
      });

      test('MachineOffCommand has no grbl wire form', () {
        expect(translator.translate(const MachineOffCommand()), isNull);
      });
    },
  );

  // State re-sync queries (§spec:residual-grblhal-leakage). The lifecycle
  // cubit issues these typed commands at connect time and after a report
  // gap; grbl renders the wire strings, LinuxCNC no-ops.
  group(
    'GrblCommandTranslator re-sync query wire output (§spec:mdi-console)',
    () {
      const translator = GrblCommandTranslator();

      test('FixtureOffsetsRequestCommand renders \$#', () {
        final wire = translator.translate(const FixtureOffsetsRequestCommand());
        expect(_grblText(wire), equals(r'$#'));
      });

      test('ParserStateRequestCommand renders \$G', () {
        final wire = translator.translate(const ParserStateRequestCommand());
        expect(_grblText(wire), equals(r'$G'));
      });

      test('SettingsRequestCommand renders \$\$', () {
        final wire = translator.translate(const SettingsRequestCommand());
        expect(_grblText(wire), equals(r'$$'));
      });
    },
  );

  group(
    'LinuxCncCommandTranslator no-ops re-sync queries (§spec:mdi-console)',
    () {
      const translator = LinuxCncCommandTranslator();

      test('ParserStateRequestCommand has no LinuxCNC frame', () {
        expect(translator.translate(const ParserStateRequestCommand()), isNull);
      });

      test('SettingsRequestCommand has no LinuxCNC frame', () {
        expect(translator.translate(const SettingsRequestCommand()), isNull);
      });
    },
  );

  // The stored offsets and positions (§spec:linuxcnc-backend): the status
  // channel carries the active work offset alone, so the offsets query asks
  // the bridge for the interpreter's stored parameters.
  test('LinuxCnc renders FixtureOffsetsRequestCommand as a parameters '
      'request', () {
    final frame = _jogFrame(
      const LinuxCncCommandTranslator().translate(
        const FixtureOffsetsRequestCommand(),
      ),
    );

    expect(frame, {'type': 'parameters'});
  });

  // Operator MDI console send (§spec:mdi-console). The console's raw line
  // crosses the seam as a SystemCommand; each backend renders it. grbl
  // passes the line to its text channel verbatim (grbl owns $); LinuxCNC
  // wraps it in the bridge `mdi` frame with no $-guard or syntax inspection.
  group('SystemCommand console routing (§spec:mdi-console)', () {
    const grbl = GrblCommandTranslator();
    const lcnc = LinuxCncCommandTranslator();

    test('LinuxCnc wraps a G-code line in an mdi frame', () {
      final frame = _jogFrame(lcnc.translate(const SystemCommand('G0 X10')));
      expect(frame['name'], 'mdi');
      final args = frame['args']! as Map<String, Object?>;
      expect(args['command'], 'G0 X10');
    });

    test('LinuxCnc wraps a grbl \$-command in an mdi frame too '
        '(no \$-guard — the interpreter rejects it)', () {
      final frame = _jogFrame(lcnc.translate(const SystemCommand(r'$$')));
      expect(frame['name'], 'mdi');
      final args = frame['args']! as Map<String, Object?>;
      expect(args['command'], r'$$');
    });

    test('grbl sends the raw line to its text channel verbatim', () {
      final wire = grbl.translate(const SystemCommand('G0 X10'));
      expect(_grblText(wire), 'G0 X10');
    });

    test('grbl passes a \$-command through verbatim (grbl owns \$)', () {
      final wire = grbl.translate(const SystemCommand(r'$$'));
      expect(_grblText(wire), r'$$');
    });
  });

  // Override setters (§spec:linuxcnc-display-supplant). LinuxCNC takes an
  // absolute scale (1.0 = 100%); the command carries the resolved target
  // percent the OverrideService computed. grblHAL steps its own register
  // from the relative adjustment and ignores the target.
  group('Override setter translation (§spec:linuxcnc-display-supplant)', () {
    const lcnc = LinuxCncCommandTranslator();
    const grbl = GrblCommandTranslator();

    test('LinuxCnc feed override sends an absolute scale frame', () {
      final frame = _jogFrame(
        lcnc.translate(
          const FeedOverrideCommand(
            OverrideAdjustment.coarseIncrease,
            targetPercent: 110,
          ),
        ),
      );
      expect(frame['name'], 'feed_override');
      final args = frame['args']! as Map<String, Object?>;
      expect(args['scale'], closeTo(1.1, 1e-9));
    });

    test('LinuxCnc rapid override sends an absolute scale frame', () {
      final frame = _jogFrame(
        lcnc.translate(
          const RapidOverrideCommand(
            OverrideAdjustment.half,
            targetPercent: 50,
          ),
        ),
      );
      expect(frame['name'], 'rapid_override');
      final args = frame['args']! as Map<String, Object?>;
      expect(args['scale'], closeTo(0.5, 1e-9));
    });

    test('LinuxCnc spindle override sends an absolute scale frame', () {
      final frame = _jogFrame(
        lcnc.translate(
          const SpindleOverrideCommand(
            OverrideAdjustment.fineDecrease,
            targetPercent: 99,
          ),
        ),
      );
      expect(frame['name'], 'spindle_override');
      final args = frame['args']! as Map<String, Object?>;
      expect(args['scale'], closeTo(0.99, 1e-9));
    });

    test('LinuxCnc override with no resolved target has no frame', () {
      expect(
        lcnc.translate(const FeedOverrideCommand(OverrideAdjustment.reset)),
        isNull,
      );
    });

    test('grbl feed override ignores the target and steps its register', () {
      final wire = grbl.translate(
        const FeedOverrideCommand(
          OverrideAdjustment.coarseIncrease,
          targetPercent: 110,
        ),
      );
      // grbl's coarse-increase realtime byte, unaffected by the target.
      expect(wire, isA<BinaryWireCommand>());
    });
  });

  // Limit-override recovery (§spec:linuxcnc-display-supplant): LinuxCNC-only.
  group(
    'Limit-override recovery translation (§spec:linuxcnc-display-supplant)',
    () {
      const lcnc = LinuxCncCommandTranslator();
      const grbl = GrblCommandTranslator();

      test('LinuxCnc sends an override_limits frame', () {
        final frame = _jogFrame(lcnc.translate(const OverrideLimitsCommand()));
        expect(frame['name'], 'override_limits');
      });

      test('grbl leaves OverrideLimits unsupported by omission', () {
        expect(grbl.translate(const OverrideLimitsCommand()), isNull);
      });
    },
  );

  // Manual spindle and coolant (§spec:linuxcnc-display-supplant): LinuxCNC-only.
  group(
    'Manual spindle/coolant translation (§spec:linuxcnc-display-supplant)',
    () {
      const lcnc = LinuxCncCommandTranslator();
      const grbl = GrblCommandTranslator();

      test('LinuxCnc spindle CW carries direction 1 and speed', () {
        final frame = _jogFrame(
          lcnc.translate(
            const ManualSpindleCommand(SpindleDirection.clockwise, rpm: 12000),
          ),
        );
        expect(frame['name'], 'spindle');
        final args = frame['args']! as Map<String, Object?>;
        expect(args['direction'], 1);
        expect(args['speed'], 12000);
      });

      test('LinuxCnc spindle off carries direction 0 and omits speed', () {
        final frame = _jogFrame(
          lcnc.translate(const ManualSpindleCommand(SpindleDirection.off)),
        );
        final args = frame['args']! as Map<String, Object?>;
        expect(args['direction'], 0);
        expect(args.containsKey('speed'), isFalse);
      });

      test('LinuxCnc flood on maps to the flood frame', () {
        final frame = _jogFrame(
          lcnc.translate(const CoolantCommand(CoolantChannel.flood, on: true)),
        );
        expect(frame['name'], 'flood');
        expect((frame['args']! as Map<String, Object?>)['on'], isTrue);
      });

      test('LinuxCnc mist off maps to the mist frame', () {
        final frame = _jogFrame(
          lcnc.translate(const CoolantCommand(CoolantChannel.mist, on: false)),
        );
        expect(frame['name'], 'mist');
        expect((frame['args']! as Map<String, Object?>)['on'], isFalse);
      });

      test('grbl leaves manual spindle/coolant unsupported by omission', () {
        expect(
          grbl.translate(
            const ManualSpindleCommand(SpindleDirection.clockwise),
          ),
          isNull,
        );
        expect(
          grbl.translate(const CoolantCommand(CoolantChannel.flood, on: true)),
          isNull,
        );
      });
    },
  );

  // M6 tool-change acknowledgement (§spec:linuxcnc-display-supplant): one
  // operator gesture, two backend mechanisms — LinuxCNC drives the HAL
  // handshake, grblHAL resumes its paused stream with a cycle-start.
  group('Tool-change acknowledgement (§spec:linuxcnc-display-supplant)', () {
    const lcnc = LinuxCncCommandTranslator();
    const grbl = GrblCommandTranslator();

    test('LinuxCnc maps ToolChanged to a tool_changed frame', () {
      final frame = _jogFrame(lcnc.translate(const ToolChangedCommand()));
      expect(frame['name'], 'tool_changed');
    });

    test('grbl maps ToolChanged to a cycle-start realtime byte', () {
      final wire = grbl.translate(const ToolChangedCommand());
      expect(wire, isA<BinaryWireCommand>());
    });
  });
}
