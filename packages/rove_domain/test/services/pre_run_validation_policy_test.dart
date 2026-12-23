import 'package:gcode_core/gcode_core.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

const StartModes _powerOn = (
  distance: DistanceMode.absolute,
  units: UnitMode.millimeters,
);
const StartModes _incrementalInches = (
  distance: DistanceMode.incremental,
  units: UnitMode.inches,
);

ActiveCodes _codes(List<String> gCodes) => ActiveCodes(gCodes: gCodes);

void main() {
  // @spec §spec:implicit-state-analysis — a mode the program assumes is
  // the controller's reported one, and the power-on mode while the
  // controller's is unknown.
  // @spec §spec:derived-state — the start modes depend on their own
  // previous result while a run holds the link, so they take it as an
  // input.
  group('PreRunValidationPolicy.startModes', () {
    test('the power-on modes are absolute millimetres', () {
      expect(PreRunValidationPolicy.powerOnStartModes, _powerOn);
    });

    final cases =
        <
          ({
            String name,
            StartModes? held,
            bool runHoldsLink,
            bool validationHoldsMachine,
            ActiveCodes? modalState,
            Set<ModalField> assumed,
            StartModes expected,
          })
        >[
          (
            name: 'power-on modes while the modal state is unknown',
            held: null,
            runHoldsLink: false,
            validationHoldsMachine: false,
            modalState: null,
            assumed: {ModalField.distanceMode, ModalField.units},
            expected: _powerOn,
          ),
          (
            name: 'the controller modes for both assumed fields',
            held: null,
            runHoldsLink: false,
            validationHoldsMachine: false,
            modalState: _codes(['G91', 'G20']),
            assumed: {ModalField.distanceMode, ModalField.units},
            expected: _incrementalInches,
          ),
          (
            name: 'the program sets both modes itself',
            held: null,
            runHoldsLink: false,
            validationHoldsMachine: false,
            modalState: _codes(['G91', 'G20']),
            assumed: {},
            expected: _powerOn,
          ),
          (
            name: 'only the distance mode is assumed',
            held: null,
            runHoldsLink: false,
            validationHoldsMachine: false,
            modalState: _codes(['G91', 'G20']),
            assumed: {ModalField.distanceMode},
            expected: (
              distance: DistanceMode.incremental,
              units: UnitMode.millimeters,
            ),
          ),
          (
            name: 'only the units are assumed',
            held: null,
            runHoldsLink: false,
            validationHoldsMachine: false,
            modalState: _codes(['G91', 'G20']),
            assumed: {ModalField.units},
            expected: (distance: DistanceMode.absolute, units: UnitMode.inches),
          ),
          (
            name: 'the controller holds the power-on modes',
            held: null,
            runHoldsLink: false,
            validationHoldsMachine: false,
            modalState: _codes(['G90', 'G21']),
            assumed: {ModalField.distanceMode, ModalField.units},
            expected: _powerOn,
          ),
          (
            name: 'another assumed field moves neither mode',
            held: null,
            runHoldsLink: false,
            validationHoldsMachine: false,
            modalState: _codes(['G91', 'G20']),
            assumed: {ModalField.feedRate, ModalField.wcs},
            expected: _powerOn,
          ),
          (
            name: 'the held modes while a run holds the link',
            held: _incrementalInches,
            runHoldsLink: true,
            validationHoldsMachine: false,
            modalState: _codes(['G90', 'G21']),
            assumed: {ModalField.distanceMode, ModalField.units},
            expected: _incrementalInches,
          ),
          (
            name: 'the held modes while a run holds the link, modal unknown',
            held: _incrementalInches,
            runHoldsLink: true,
            validationHoldsMachine: false,
            modalState: null,
            assumed: {},
            expected: _incrementalInches,
          ),
          (
            name: 'the held modes are not read once the run lets go',
            held: _incrementalInches,
            runHoldsLink: false,
            validationHoldsMachine: false,
            modalState: _codes(['G90', 'G21']),
            assumed: {ModalField.distanceMode, ModalField.units},
            expected: _powerOn,
          ),
          (
            name: 'a run with nothing held derives the modes',
            held: null,
            runHoldsLink: true,
            validationHoldsMachine: false,
            modalState: _codes(['G91', 'G20']),
            assumed: {ModalField.distanceMode, ModalField.units},
            expected: _incrementalInches,
          ),
          (
            name: 'the held modes while a validation holds the machine',
            held: _incrementalInches,
            runHoldsLink: false,
            validationHoldsMachine: true,
            modalState: _codes(['G90', 'G21']),
            assumed: {ModalField.distanceMode, ModalField.units},
            expected: _incrementalInches,
          ),
          (
            name: 'a validation with nothing held derives the modes',
            held: null,
            runHoldsLink: false,
            validationHoldsMachine: true,
            modalState: _codes(['G91', 'G20']),
            assumed: {ModalField.distanceMode, ModalField.units},
            expected: _incrementalInches,
          ),
        ];

    for (final c in cases) {
      test(c.name, () {
        expect(
          PreRunValidationPolicy.startModes(
            held: c.held,
            runHoldsLink: c.runHoldsLink,
            validationHoldsMachine: c.validationHoldsMachine,
            modalState: c.modalState,
            assumed: c.assumed,
          ),
          c.expected,
        );
      });
    }
  });

  // @spec §spec:jogging — a jog is active from its send, so the machine
  // is not at rest for a start while one is.
  group('PreRunValidationPolicy.atRestForStart', () {
    for (final controllerAtRest in [false, true]) {
      for (final jogActive in [false, true]) {
        test('controller at rest $controllerAtRest, jog $jogActive', () {
          expect(
            PreRunValidationPolicy.atRestForStart(
              controllerAtRest: controllerAtRest,
              jogActive: jogActive,
            ),
            controllerAtRest && !jogActive,
          );
        });
      }
    }
  });

  // @spec §spec:pre-run-validation — a program whose moves are all
  // absolute reads no start position; during a run the position the run
  // began from holds.
  group('PreRunValidationPolicy.startPosition', () {
    final here = Point.xyz(1, 2, 3);
    final runStart = Point.xyz(7, 8, 9);

    test('none for a shape that does not depend on it', () {
      for (final runHoldsLink in [false, true]) {
        expect(
          PreRunValidationPolicy.startPosition(
            dependsOnStart: false,
            validationHoldsMachine: false,
            validationStart: null,
            runStart: runStart,
            runHoldsLink: runHoldsLink,
            machinePosition: here,
            atRest: true,
          ),
          isNull,
        );
      }
    });

    test('the machine position for a shape that depends on it', () {
      expect(
        PreRunValidationPolicy.startPosition(
          dependsOnStart: true,
          validationHoldsMachine: false,
          validationStart: null,
          runStart: null,
          runHoldsLink: false,
          machinePosition: here,
          atRest: true,
        ),
        (machine: here, atRest: true),
      );
    });

    test('a shape not yet parsed is read as depending on it', () {
      expect(
        PreRunValidationPolicy.startPosition(
          dependsOnStart: null,
          validationHoldsMachine: false,
          validationStart: null,
          runStart: null,
          runHoldsLink: false,
          machinePosition: here,
          atRest: false,
        ),
        (machine: here, atRest: false),
      );
    });

    test('an unknown machine position is carried as unknown', () {
      expect(
        PreRunValidationPolicy.startPosition(
          dependsOnStart: true,
          validationHoldsMachine: false,
          validationStart: null,
          runStart: null,
          runHoldsLink: false,
          machinePosition: null,
          atRest: true,
        ),
        (machine: null, atRest: true),
      );
    });

    test('where the run began, at rest, while the run holds the link', () {
      expect(
        PreRunValidationPolicy.startPosition(
          dependsOnStart: true,
          validationHoldsMachine: false,
          validationStart: null,
          runStart: runStart,
          runHoldsLink: true,
          machinePosition: here,
          atRest: false,
        ),
        (machine: runStart, atRest: true),
      );
    });

    test('the moving machine position for a run whose start no one '
        'recorded', () {
      expect(
        PreRunValidationPolicy.startPosition(
          dependsOnStart: true,
          validationHoldsMachine: false,
          validationStart: null,
          runStart: null,
          runHoldsLink: true,
          machinePosition: here,
          atRest: false,
        ),
        (machine: here, atRest: false),
      );
    });

    test('a recorded run start is not read once the run lets go', () {
      expect(
        PreRunValidationPolicy.startPosition(
          dependsOnStart: true,
          validationHoldsMachine: false,
          validationStart: null,
          runStart: runStart,
          runHoldsLink: false,
          machinePosition: here,
          atRest: true,
        ),
        (machine: here, atRest: true),
      );
    });

    test('where the validation began while it holds the machine', () {
      final validationStart = (machine: Point.xyz(4, 5, 6), atRest: true);
      for (final runHoldsLink in [false, true]) {
        expect(
          PreRunValidationPolicy.startPosition(
            dependsOnStart: true,
            validationHoldsMachine: true,
            validationStart: validationStart,
            runStart: runStart,
            runHoldsLink: runHoldsLink,
            machinePosition: here,
            atRest: false,
          ),
          validationStart,
        );
      }
    });

    test('none while a validation that began from none holds the '
        'machine', () {
      expect(
        PreRunValidationPolicy.startPosition(
          dependsOnStart: null,
          validationHoldsMachine: true,
          validationStart: null,
          runStart: null,
          runHoldsLink: false,
          machinePosition: here,
          atRest: true,
        ),
        isNull,
      );
    });

    test('none for a shape that does not depend on it while a validation '
        'holds the machine', () {
      expect(
        PreRunValidationPolicy.startPosition(
          dependsOnStart: false,
          validationHoldsMachine: true,
          validationStart: (machine: here, atRest: true),
          runStart: null,
          runHoldsLink: false,
          machinePosition: here,
          atRest: true,
        ),
        isNull,
      );
    });
  });

  // @spec §spec:pre-run-validation — no check runs from a start position
  // the machine is moving through.
  group('PreRunValidationPolicy.startIsMoving', () {
    final here = Point.xyz(1, 2, 3);
    final cases =
        <
          ({String name, bool envelopeKnown, StartPosition? start, bool moving})
        >[
          (
            name: 'moving through a start position the check reads',
            envelopeKnown: true,
            start: (machine: here, atRest: false),
            moving: true,
          ),
          (
            name: 'at rest',
            envelopeKnown: true,
            start: (machine: here, atRest: true),
            moving: false,
          ),
          (
            name: 'the shape reads no start position',
            envelopeKnown: true,
            start: null,
            moving: false,
          ),
          (
            name: 'no envelope to check against',
            envelopeKnown: false,
            start: (machine: here, atRest: false),
            moving: false,
          ),
          (
            name: 'no envelope and no start position',
            envelopeKnown: false,
            start: null,
            moving: false,
          ),
        ];

    for (final c in cases) {
      test(c.name, () {
        expect(
          PreRunValidationPolicy.startIsMoving(
            envelopeKnown: c.envelopeKnown,
            start: c.start,
          ),
          c.moving,
        );
      });

      test('${c.name}: waits for rest only for a parsed shape', () {
        expect(
          PreRunValidationPolicy.waitsForRest(
            envelopeKnown: c.envelopeKnown,
            start: c.start,
            shapeParsed: true,
          ),
          c.moving,
        );
        expect(
          PreRunValidationPolicy.waitsForRest(
            envelopeKnown: c.envelopeKnown,
            start: c.start,
            shapeParsed: false,
          ),
          isFalse,
        );
      });
    }
  });

  // @spec §spec:pre-run-validation — while a blocking Stage 1 finding
  // stands, Stage 2 does not run, and a Stage 1 result with no envelope
  // starts it unless the program holds characters the controller refuses.
  group('PreRunValidationPolicy.stage2MayStart', () {
    for (final stage1Held in [false, true]) {
      for (final blockingFindings in <bool?>[null, false, true]) {
        for (final refusedCharacters in [false, true]) {
          for (final configurationKnown in [false, true]) {
            for (final machineFreeToRun in [false, true]) {
              final expected =
                  stage1Held &&
                  machineFreeToRun &&
                  switch (blockingFindings) {
                    null => !refusedCharacters && configurationKnown,
                    final blocking => !blocking,
                  };
              test('Stage 1 held $stage1Held, blocking $blockingFindings, '
                  'refused characters $refusedCharacters, configuration '
                  'known $configurationKnown, machine free '
                  '$machineFreeToRun', () {
                expect(
                  PreRunValidationPolicy.stage2MayStart(
                    stage1Held: stage1Held,
                    blockingFindings: blockingFindings,
                    refusedCharacters: refusedCharacters,
                    configurationKnown: configurationKnown,
                    machineFreeToRun: machineFreeToRun,
                  ),
                  expected,
                );
              });
            }
          }
        }
      }
    }
  });

  // @spec §spec:implicit-state-analysis — the controller is asked for its
  // modal state when a comparison is about to be made.
  group('PreRunValidationPolicy.asksForModalState', () {
    for (final occasion in ModalStateOccasion.values) {
      for (final assumes in [false, true]) {
        for (final known in [false, true]) {
          for (final operational in [false, true]) {
            final expected =
                operational &&
                assumes &&
                (occasion == ModalStateOccasion.programRead || !known);
            test('$occasion, assumes $assumes, known $known, operational '
                '$operational', () {
              expect(
                PreRunValidationPolicy.asksForModalState(
                  occasion: occasion,
                  programAssumesState: assumes,
                  modalStateKnown: known,
                  operational: operational,
                ),
                expected,
              );
            });
          }
        }
      }
    }

    test('a program read asks again for a modal state already known', () {
      expect(
        PreRunValidationPolicy.asksForModalState(
          occasion: ModalStateOccasion.programRead,
          programAssumesState: true,
          modalStateKnown: true,
          operational: true,
        ),
        isTrue,
      );
    });

    test('a run that ended asks only for a modal state not known', () {
      expect(
        PreRunValidationPolicy.asksForModalState(
          occasion: ModalStateOccasion.runEnded,
          programAssumesState: true,
          modalStateKnown: true,
          operational: true,
        ),
        isFalse,
      );
      expect(
        PreRunValidationPolicy.asksForModalState(
          occasion: ModalStateOccasion.runEnded,
          programAssumesState: true,
          modalStateKnown: false,
          operational: true,
        ),
        isTrue,
      );
    });
  });
}
