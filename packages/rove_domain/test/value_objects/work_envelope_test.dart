import 'package:gcode_core/gcode_core.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

void main() {
  /// @spec §spec:work-envelope-protection — WorkEnvelope represents machine work area bounds
  group('WorkEnvelope Value Object', () {
    late BoundingBox testBounds;

    setUp(() {
      testBounds = BoundingBox(
        minBounds: vm.Vector3(-100.0, -200.0, -50.0),
        maxBounds: vm.Vector3(0.0, 0.0, 0.0),
      );
    });

    group('Construction', () {
      test(
        'should create work envelope with bounds and default clearance height',
        () {
          final envelope = WorkEnvelope(bounds: testBounds);

          expect(envelope.bounds, equals(testBounds));
          expect(envelope.clearanceHeight, equals(0.0));
        },
      );

      test('should create work envelope with custom clearance height', () {
        final envelope = WorkEnvelope(
          bounds: testBounds,
          clearanceHeight: -5.0,
        );

        expect(envelope.bounds, equals(testBounds));
        expect(envelope.clearanceHeight, equals(-5.0));
      });
    });

    group('Equality', () {
      test('should be equal when bounds match', () {
        final envelope1 = WorkEnvelope(bounds: testBounds);

        final envelope2 = WorkEnvelope(bounds: testBounds);

        expect(envelope1, equals(envelope2));
        expect(envelope1.hashCode, equals(envelope2.hashCode));
      });

      test('should not be equal when bounds differ', () {
        final envelope1 = WorkEnvelope(bounds: testBounds);

        final differentBounds = BoundingBox(
          minBounds: vm.Vector3(-50.0, -100.0, -25.0),
          maxBounds: vm.Vector3(0.0, 0.0, 0.0),
        );

        final envelope2 = WorkEnvelope(bounds: differentBounds);

        expect(envelope1, isNot(equals(envelope2)));
      });
    });

    group('copyWith', () {
      test('should create copy with updated bounds', () {
        final original = WorkEnvelope(bounds: testBounds);

        final newBounds = BoundingBox(
          minBounds: vm.Vector3(-50.0, -100.0, -25.0),
          maxBounds: vm.Vector3(0.0, 0.0, 0.0),
        );

        final updated = original.copyWith(bounds: newBounds);

        expect(updated.bounds, equals(newBounds));
        expect(
          updated.clearanceHeight,
          equals(original.clearanceHeight),
        ); // preserved
      });

      test('should create copy with updated clearance height', () {
        final original = WorkEnvelope(bounds: testBounds, clearanceHeight: 5.0);

        final updated = original.copyWith(clearanceHeight: 10.0);

        expect(updated.bounds, equals(testBounds)); // preserved
        expect(updated.clearanceHeight, equals(10.0));
      });
    });

    group('Geometric Properties', () {
      test('should calculate dimensions correctly', () {
        final envelope = WorkEnvelope(bounds: testBounds);

        final dimensions = envelope.dimensions;
        expect(dimensions.x, equals(100.0)); // 0 - (-100)
        expect(dimensions.y, equals(200.0)); // 0 - (-200)
        expect(dimensions.z, equals(50.0)); // 0 - (-50)
      });

      test('should calculate center point correctly', () {
        final envelope = WorkEnvelope(bounds: testBounds);

        final center = envelope.center;
        expect(center.x, equals(-50.0)); // (-100 + 0) / 2
        expect(center.y, equals(-100.0)); // (-200 + 0) / 2
        expect(center.z, equals(-25.0)); // (-50 + 0) / 2
      });
    });

    group('Boundary Checking', () {
      test('should check if point is within envelope', () {
        final envelope = WorkEnvelope(bounds: testBounds);

        // Point inside envelope
        final insidePoint = vm.Vector3(-50.0, -100.0, -25.0);
        expect(envelope.contains(insidePoint), isTrue);

        // Point outside envelope
        final outsidePoint = vm.Vector3(10.0, 10.0, 10.0);
        expect(envelope.contains(outsidePoint), isFalse);

        // Point on boundary
        final boundaryPoint = vm.Vector3(0.0, 0.0, 0.0);
        expect(envelope.contains(boundaryPoint), isTrue);
      });

      test('should check if movement would exceed envelope', () {
        final envelope = WorkEnvelope(bounds: testBounds);

        final currentPosition = vm.Vector3(-50.0, -100.0, -25.0);

        // Safe movement
        final safeMovement = vm.Vector3(10.0, 20.0, 5.0);
        expect(
          envelope.wouldExceedBounds(currentPosition, safeMovement),
          isFalse,
        );

        // Unsafe movement
        final unsafeMovement = vm.Vector3(100.0, 200.0, 50.0);
        expect(
          envelope.wouldExceedBounds(currentPosition, unsafeMovement),
          isTrue,
        );
      });
    });

    group('toString', () {
      test('should provide meaningful string representation', () {
        final envelope = WorkEnvelope(bounds: testBounds);

        final result = envelope.toString();
        expect(result, contains('WorkEnvelope'));
        expect(result, contains('-100.0'));
        expect(result, contains('-200.0'));
        expect(result, contains('-50.0'));
        expect(result, contains('mm'));
      });
    });

    group('fromConfiguration', () {
      late MachineConfiguration travelConfig;

      setUp(() {
        travelConfig = MachineConfiguration(
          settings: {
            130: const ConfigurationEntry(index: 130, value: '-200.0'),
            131: const ConfigurationEntry(index: 131, value: '-300.0'),
            132: const ConfigurationEntry(index: 132, value: '-150.0'),
          },
        );
      });

      test(
        'should create work envelope from configuration with travel limits',
        () {
          final workEnvelope = WorkEnvelope.fromConfiguration(travelConfig);

          expect(workEnvelope, isNotNull);
          expect(workEnvelope!.bounds.minBounds.x, equals(-200.0));
          expect(workEnvelope.bounds.minBounds.y, equals(-300.0));
          expect(workEnvelope.bounds.minBounds.z, equals(-150.0));
          expect(workEnvelope.bounds.maxBounds.x, equals(0.0));
          expect(workEnvelope.bounds.maxBounds.y, equals(0.0));
          expect(workEnvelope.bounds.maxBounds.z, equals(0.0));
        },
      );

      test('should return null when missing required travel settings', () {
        final incompleteConfig = MachineConfiguration(
          settings: {
            130: const ConfigurationEntry(index: 130, value: '-200.0'),
            // Missing Y and Z travel settings
          },
        );

        final workEnvelope = WorkEnvelope.fromConfiguration(incompleteConfig);
        expect(workEnvelope, isNull);
      });

      // grblHAL's machine_limits.c, limits_set_work_envelope: the MPos
      // range follows $23 only with force-origin ($22 bit 3), and loses
      // the pull-off ($27) at the homed end, and at the far end too
      // without force-origin, while hard limits ($21) are enabled.
      group('derives each axis from the homing settings', () {
        const travelX = 200.0;
        const travelY = 300.0;
        const travelZ = 150.0;
        const pullOff = 2.0;
        const homingEnable = 1;
        const forceOrigin = 8;
        const xHomesNegative = 1;

        WorkEnvelope envelopeOf({
          int hardLimits = 0,
          int homing = homingEnable,
          int directionInvert = 0,
        }) => WorkEnvelope.fromConfiguration(
          MachineConfiguration(
            settings: {
              for (final (index, value) in [
                (130, '$travelX'),
                (131, '$travelY'),
                (132, '$travelZ'),
                (21, '$hardLimits'),
                (22, '$homing'),
                (23, '$directionInvert'),
                (27, '$pullOff'),
              ])
                index: ConfigurationEntry(index: index, value: value),
            },
          ),
        )!;

        void expectRange(
          WorkEnvelope envelope,
          (double, double) x,
          (double, double) y,
          (double, double) z,
        ) {
          final min = envelope.bounds.minBounds;
          final max = envelope.bounds.maxBounds;
          expect((min.x, max.x), x, reason: 'X');
          expect((min.y, max.y), y, reason: 'Y');
          expect((min.z, max.z), z, reason: 'Z');
        }

        test('without force-origin, every axis runs from -travel to 0', () {
          for (final directionInvert in const [0, 7]) {
            expectRange(
              envelopeOf(directionInvert: directionInvert),
              (-travelX, 0.0),
              (-travelY, 0.0),
              (-travelZ, 0.0),
            );
          }
        });

        test('without force-origin and with hard limits, both ends lose '
            'the pull-off, whichever way an axis homes', () {
          for (final directionInvert in const [0, 7]) {
            expectRange(
              envelopeOf(hardLimits: 1, directionInvert: directionInvert),
              (-travelX + pullOff, -pullOff),
              (-travelY + pullOff, -pullOff),
              (-travelZ + pullOff, -pullOff),
            );
          }
        });

        test('with force-origin, an axis homing positive runs from '
            '-travel to 0, and one homing negative from 0 to travel', () {
          expectRange(
            envelopeOf(
              homing: homingEnable | forceOrigin,
              directionInvert: xHomesNegative,
            ),
            (0.0, travelX),
            (-travelY, 0.0),
            (-travelZ, 0.0),
          );
        });

        test('with force-origin and hard limits, the far end loses the '
            'pull-off', () {
          expectRange(
            envelopeOf(
              hardLimits: 1,
              homing: homingEnable | forceOrigin,
              directionInvert: xHomesNegative,
            ),
            (0.0, travelX - pullOff),
            (-travelY + pullOff, 0.0),
            (-travelZ + pullOff, 0.0),
          );
        });
      });

      // grblHAL bounds only the axes its homing cycles ($44-$49) home; an
      // axis outside them has no soft-limit range (`machine_limits.c`,
      // `limits_set_homing_axes`, `limits_set_work_envelope`).
      group('the homing cycle', () {
        MachineConfiguration withCycles(Map<int, String> cycles) =>
            MachineConfiguration(
              settings: {
                for (final (index, value) in [
                  (130, '200'),
                  (131, '300'),
                  (132, '150'),
                  ...cycles.entries.map((e) => (e.key, e.value)),
                ])
                  index: ConfigurationEntry(index: index, value: value),
              },
            );

        test('gives a range to every axis it homes', () {
          final config = withCycles({44: '4', 45: '3'});

          expect(WorkEnvelope.fromConfiguration(config), isNotNull);
        });

        test('leaves an axis it does not home without a range', () {
          final config = withCycles({44: '4', 45: '1'});

          expect(WorkEnvelope.axisRange(config, Axis.y), isNull);
          expect(WorkEnvelope.axisRange(config, Axis.z), isNotNull);
          expect(WorkEnvelope.fromConfiguration(config), isNull);
        });
      });

      test('should handle absolute values for travel settings', () {
        final configWithPositive = MachineConfiguration(
          settings: {
            130: const ConfigurationEntry(index: 130, value: '200.0'),
            131: const ConfigurationEntry(index: 131, value: '300.0'),
            132: const ConfigurationEntry(index: 132, value: '150.0'),
          },
        );

        final workEnvelope = WorkEnvelope.fromConfiguration(configWithPositive);

        expect(workEnvelope, isNotNull);
        expect(workEnvelope!.bounds.minBounds.x, equals(-200.0));
        expect(workEnvelope.bounds.minBounds.y, equals(-300.0));
        expect(workEnvelope.bounds.minBounds.z, equals(-150.0));
      });

      /// @spec §spec:work-envelope-protection — a controller that reports
      /// each axis's soft-limit range directly, as LinuxCNC does, gives
      /// the envelope those ranges, whichever side of zero they lie on.
      group('reported soft limits', () {
        final config = MachineConfiguration(
          settings: {
            130: const ConfigurationEntry(index: 130, value: '300.0'),
            131: const ConfigurationEntry(index: 131, value: '300.0'),
            132: const ConfigurationEntry(index: 132, value: '100.0'),
          },
          softLimits: {
            Axis.x: (0.0, 300.0),
            Axis.y: (-150.0, 150.0),
            Axis.z: (-100.0, 0.0),
          },
        );

        test('give each axis its reported range', () {
          expect(WorkEnvelope.axisRange(config, Axis.x), (0.0, 300.0));
          expect(WorkEnvelope.axisRange(config, Axis.y), (-150.0, 150.0));
          expect(WorkEnvelope.axisRange(config, Axis.z), (-100.0, 0.0));
        });

        test('bound the envelope', () {
          final envelope = WorkEnvelope.fromConfiguration(config)!;

          expect(envelope.bounds.minBounds, vm.Vector3(0.0, -150.0, -100.0));
          expect(envelope.bounds.maxBounds, vm.Vector3(300.0, 150.0, 0.0));
        });

        // An axis the controller does not bound to a real range has none,
        // as an axis outside grblHAL's homing cycle has none.
        group('leave an axis without a range when they are', () {
          MachineConfiguration withY((double, double) y) =>
              config.copyWith(softLimits: {...config.softLimits, Axis.y: y});

          final cases = {
            'inverted': (150.0, -150.0),
            'zero-span': (20.0, 20.0),
            'NaN': (double.nan, 150.0),
            'infinite': (-150.0, double.infinity),
            // LinuxCNC's default for an axis its INI leaves unconfigured.
            'unconfigured (±1e99)': (-1e99, 1e99),
            'beyond 100 m': (0.0, 100001.0), // mm
          };
          for (final MapEntry(key: name, value: y) in cases.entries) {
            test(name, () {
              final reported = withY(y);

              expect(WorkEnvelope.axisRange(reported, Axis.y), isNull);
              expect(WorkEnvelope.axisRange(reported, Axis.x), (0.0, 300.0));
              expect(WorkEnvelope.fromConfiguration(reported), isNull);
            });
          }

          test('missing, on a machine with only X and Z configured', () {
            final xz = config.copyWith(
              softLimits: {
                Axis.x: (0.0, 300.0),
                Axis.y: (-1e99, 1e99),
                Axis.z: (-100.0, 0.0),
              },
            );

            expect(WorkEnvelope.axisRange(xz, Axis.x), (0.0, 300.0));
            expect(WorkEnvelope.axisRange(xz, Axis.y), isNull);
            expect(WorkEnvelope.axisRange(xz, Axis.z), (-100.0, 0.0));
            expect(WorkEnvelope.fromConfiguration(xz), isNull);
          });
        });

        test('survive a copy and take part in equality', () {
          expect(
            config,
            isNot(equals(MachineConfiguration(settings: config.settings))),
          );
          expect(
            config.copyWith(isComplete: true).softLimits,
            config.softLimits,
          );
          expect(
            config
                .withSetting(const ConfigurationEntry(index: 130, value: '1'))
                .softLimits,
            config.softLimits,
          );
        });
      });
    });
  });
}
