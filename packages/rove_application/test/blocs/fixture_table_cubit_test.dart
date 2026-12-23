import 'dart:async';

import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:cnc_machine_domain/testing.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_application/src/services/machine_message_distributor.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

import '../support/in_memory_profile_repository.dart';

class MockMachineMessageDistributor extends Mock
    implements MachineMessageDistributor {}

class MockCommunicationRepository extends Mock
    implements CommunicationRepository {}

void main() {
  group('FixtureTableCubit', () {
    late FixtureTableCubit cubit;
    late MockMachineMessageDistributor mockDistributor;
    late StreamController<FixtureOffsetUpdate> fixtureController;
    late StreamController<FirmwareWelcomeUpdate> welcomes;
    late InMemoryProfileRepository profiles;
    late FakeConnectionStateProvider link;

    /// Writes [labels] to the active profile, the labels' owner.
    Future<void> label(Map<int, String> labels) async {
      await profiles.updateProfile(
        profiles.activeProfile!.id,
        (profile) => profile.copyWith(fixtureLabels: labels),
      );
      await pumpEventQueue();
    }

    /// The controller reports that it started, as it does after a reset.
    Future<void> restart() async {
      welcomes.add(const FirmwareWelcomeUpdate(welcomeMessage: 'GrblHAL'));
      await Future<void>.delayed(Duration.zero);
    }

    setUp(() async {
      profiles = InMemoryProfileRepository();
      await profiles.addProfile(
        MachineProfile(
          id: 'shop',
          name: 'Shop',
          controllerAddress: 'controller.invalid',
        ),
      );
      mockDistributor = MockMachineMessageDistributor();
      fixtureController = StreamController<FixtureOffsetUpdate>.broadcast();
      welcomes = StreamController<FirmwareWelcomeUpdate>.broadcast();

      when(
        () => mockDistributor.fixtureOffsetUpdates,
      ).thenAnswer((_) => fixtureController.stream);
      when(
        () => mockDistributor.firmwareWelcomeUpdates,
      ).thenAnswer((_) => welcomes.stream);

      cubit = FixtureTableCubit(
        mockDistributor,
        MockCommunicationRepository(),
        profileRepository: profiles,
        link: link = FakeConnectionStateProvider.opened(),
      );
    });

    tearDown(() async {
      await cubit.close();
      await fixtureController.close();
      await welcomes.close();
      await profiles.dispose();
      await link.close();
    });

    /// @spec §spec:derived-state — the offsets are facts of the link they
    /// were reported on, and the labels are the profile's.
    group('keyed by the link', () {
      Future<void> report(int gCodeNumber, Point offset) async {
        fixtureController.add(
          FixtureOffsetUpdate(gCodeNumber: gCodeNumber, offset: offset),
        );
        await Future<void>.delayed(Duration.zero);
      }

      test('a closed link holds the labels and no reported offset', () async {
        await label({0: 'Vise'});
        await report(54, Point.xyz(100, 50, -10));
        await report(28, Point.xyz(10, 20, -5));
        expect(cubit.state.slots[0]!.offset, Point.xyz(100, 50, -10));

        link.emit(const CncDisconnected());

        expect(cubit.state.slots[0]!.label, 'Vise');
        expect(cubit.state.slots[0]!.offset, Point.xyz(0, 0, 0));
        expect(cubit.state.homePositions, isEmpty);
      });

      test('an offset from a closed link is not taken', () async {
        link.emit(const CncDisconnected());
        await report(54, Point.xyz(100, 50, -10));

        expect(cubit.state.slots, isEmpty);
      });

      test('the next link does not add to the last link\'s table', () async {
        await report(54, Point.xyz(100, 50, -10));
        link
          ..emit(const CncDisconnected())
          ..emit(
            const CncConnected(
              url: 'ws://next.test',
              machineStatus: .idle,
              backend: ControllerBackend.grblHal,
            ),
          );
        expect(cubit.state.slots, isEmpty);

        await report(55, Point.xyz(1, 2, 3));
        expect(cubit.state.slots.keys, [1]);
      });

      test('a label edit while the link is closed shows', () async {
        link.emit(const CncDisconnected());
        await label({1: 'Fixture plate'});

        expect(cubit.state.slots[1]!.label, 'Fixture plate');
      });

      /// @spec §spec:memoized-derivations — a memo keyed by the identity of
      /// the home positions reads the table on every status report.
      test('every read of a link that reported nothing gets one table, until '
          'the labels change', () async {
        await label({0: 'Vise'});
        link.emit(const CncDisconnected());

        final table = cubit.state;
        expect(cubit.state, same(table));

        await label({0: 'Fixture plate'});
        expect(cubit.state, isNot(same(table)));
        expect(cubit.state.slots[0]!.label, 'Fixture plate');
        expect(cubit.state, same(cubit.state));
      });
    });

    test('starts with empty state', () {
      expect(cubit.state.slots, isEmpty);
      expect(cubit.state.activeSlots, isEmpty);
    });

    test('updates slot from fixture offset result', () async {
      fixtureController.add(
        FixtureOffsetUpdate(
          gCodeNumber: 54,
          offset: Point.xyz(100.0, 50.0, -10.0),
        ),
      );

      await Future<void>.delayed(Duration.zero);

      expect(cubit.state.slots.length, 1);
      expect(cubit.state.slots[0]!.systemNumber, 0);
      expect(cubit.state.slots[0]!.offset, Point.xyz(100.0, 50.0, -10.0));
      expect(cubit.state.slots[0]!.gCodeName, 'G54');
    });

    // grblHAL reports G59.1 to G59.3 after G59 in one `$#` answer. Each
    // is its own slot, so the last of them does not overwrite G59.
    test('keeps G59 and G59.1 to G59.3 in slots of their own', () async {
      fixtureController
        ..add(FixtureOffsetUpdate(gCodeNumber: 59, offset: Point.xyz(5, 5, 5)))
        ..add(
          FixtureOffsetUpdate(
            gCodeNumber: 59,
            subNumber: 1,
            offset: Point.xyz(6, 6, 6),
          ),
        )
        ..add(
          FixtureOffsetUpdate(
            gCodeNumber: 59,
            subNumber: 3,
            offset: Point.xyz(8, 8, 8),
          ),
        );

      await Future<void>.delayed(Duration.zero);

      expect(cubit.state.slots[5]!.offset, Point.xyz(5, 5, 5));
      expect(cubit.state.slots[5]!.gCodeName, 'G59');
      expect(cubit.state.slots[6]!.offset, Point.xyz(6, 6, 6));
      expect(cubit.state.slots[6]!.gCodeName, 'G59.1');
      expect(cubit.state.slots[8]!.offset, Point.xyz(8, 8, 8));
      expect(cubit.state.slots[8]!.gCodeName, 'G59.3');
    });

    test('ignores G92 fixture offsets (not WCS, not home position)', () async {
      fixtureController.add(
        FixtureOffsetUpdate(gCodeNumber: 92, offset: Point.xyz(0.0, 0.0, 0.0)),
      );

      await Future<void>.delayed(Duration.zero);

      expect(cubit.state.slots, isEmpty);
      expect(cubit.state.homePositions, isEmpty);
    });

    group('G28/G30 home positions', () {
      test('captures G28 as MachineDestination', () async {
        fixtureController.add(
          FixtureOffsetUpdate(
            gCodeNumber: 28,
            offset: Point.xyz(10.0, 20.0, -5.0),
          ),
        );

        await Future<void>.delayed(Duration.zero);

        expect(cubit.state.homePositions, hasLength(1));
        final dest =
            cubit.state.homePositions[MachineDestinationKind.machineHome]!;
        expect(dest.kind, MachineDestinationKind.machineHome);
        expect(dest.label, 'Machine Home (G28)');
        expect(dest.coordinates, Point.xyz(10.0, 20.0, -5.0));
      });

      test('captures G30 as MachineDestination', () async {
        fixtureController.add(
          FixtureOffsetUpdate(
            gCodeNumber: 30,
            offset: Point.xyz(50.0, 60.0, 0.0),
          ),
        );

        await Future<void>.delayed(Duration.zero);

        expect(cubit.state.homePositions, hasLength(1));
        final dest =
            cubit.state.homePositions[MachineDestinationKind.toolChange]!;
        expect(dest.kind, MachineDestinationKind.toolChange);
        expect(dest.label, 'Tool Change (G30)');
        expect(dest.coordinates, Point.xyz(50.0, 60.0, 0.0));
      });

      test('updates G28 coordinates on subsequent responses', () async {
        fixtureController.add(
          FixtureOffsetUpdate(
            gCodeNumber: 28,
            offset: Point.xyz(10.0, 20.0, -5.0),
          ),
        );

        await Future<void>.delayed(Duration.zero);

        fixtureController.add(
          FixtureOffsetUpdate(
            gCodeNumber: 28,
            offset: Point.xyz(15.0, 25.0, -3.0),
          ),
        );

        await Future<void>.delayed(Duration.zero);

        final dest =
            cubit.state.homePositions[MachineDestinationKind.machineHome]!;
        expect(dest.coordinates, Point.xyz(15.0, 25.0, -3.0));
      });

      /// @spec §spec:derived-state — a restart may change what the
      /// controller stores, so the copies go with it
      test('a restart on the open link drops the home positions', () async {
        fixtureController.add(
          FixtureOffsetUpdate(
            gCodeNumber: 28,
            offset: Point.xyz(10.0, 20.0, -5.0),
          ),
        );

        await Future<void>.delayed(Duration.zero);
        expect(cubit.state.homePositions, isNotEmpty);

        await restart();

        expect(link.connectionState.linkOpen, isTrue);
        expect(cubit.state.homePositions, isEmpty);
      });

      test('WCS and home positions coexist independently', () async {
        fixtureController.add(
          FixtureOffsetUpdate(
            gCodeNumber: 54,
            offset: Point.xyz(100.0, 50.0, -10.0),
          ),
        );
        fixtureController.add(
          FixtureOffsetUpdate(
            gCodeNumber: 28,
            offset: Point.xyz(10.0, 20.0, -5.0),
          ),
        );

        await Future<void>.delayed(Duration.zero);

        expect(cubit.state.slots, hasLength(1));
        expect(cubit.state.homePositions, hasLength(1));
      });
    });

    test('accumulates multiple WCS slots', () async {
      fixtureController.add(
        FixtureOffsetUpdate(
          gCodeNumber: 54,
          offset: Point.xyz(100.0, 50.0, -10.0),
        ),
      );
      fixtureController.add(
        FixtureOffsetUpdate(
          gCodeNumber: 55,
          offset: Point.xyz(200.0, 75.0, -5.0),
        ),
      );

      await Future<void>.delayed(Duration.zero);

      expect(cubit.state.slots.length, 2);
      expect(cubit.state.slots[0]!.gCodeName, 'G54');
      expect(cubit.state.slots[1]!.gCodeName, 'G55');
    });

    test(
      'activeSlots returns only non-zero offsets sorted by systemNumber',
      () async {
        fixtureController.add(
          FixtureOffsetUpdate(
            gCodeNumber: 55,
            offset: Point.xyz(200.0, 75.0, -5.0),
          ),
        );
        fixtureController.add(
          FixtureOffsetUpdate(
            gCodeNumber: 54,
            offset: Point.xyz(0.0, 0.0, 0.0),
          ),
        );

        await Future<void>.delayed(Duration.zero);

        final active = cubit.state.activeSlots;
        expect(active.length, 1);
        expect(active.first.systemNumber, 1); // G55
      },
    );

    test('the profile\'s labels join the reported slots', () async {
      fixtureController.add(
        FixtureOffsetUpdate(
          gCodeNumber: 54,
          offset: Point.xyz(100.0, 50.0, -10.0),
        ),
      );

      await Future<void>.delayed(Duration.zero);

      await label({0: 'Main Vise', 1: 'Side Clamp'});

      expect(cubit.state.slots[0]!.label, 'Main Vise');
      expect(cubit.state.slots[0]!.displayLabel, 'Main Vise');
      // Slot 1 created with label even without offset data
      expect(cubit.state.slots[1]!.label, 'Side Clamp');
      expect(cubit.state.slots[1]!.displayLabel, 'Side Clamp');
    });

    test('preserves labels when offset updates arrive', () async {
      await label({0: 'Main Vise'});

      fixtureController.add(
        FixtureOffsetUpdate(
          gCodeNumber: 54,
          offset: Point.xyz(100.0, 50.0, -10.0),
        ),
      );

      await Future<void>.delayed(Duration.zero);

      expect(cubit.state.slots[0]!.label, 'Main Vise');
      expect(cubit.state.slots[0]!.offset, Point.xyz(100.0, 50.0, -10.0));
    });

    test('a restart on the open link drops the offsets', () async {
      fixtureController.add(
        FixtureOffsetUpdate(
          gCodeNumber: 54,
          offset: Point.xyz(100.0, 50.0, -10.0),
        ),
      );

      await Future<void>.delayed(Duration.zero);
      expect(cubit.state.slots, isNotEmpty);

      await restart();

      expect(cubit.state.slots, isEmpty);
      expect(cubit.state.activeSlots, isEmpty);
    });

    group('profile labels for G28/G30 home positions', () {
      test('home positions use default names when no labels applied', () async {
        fixtureController.add(
          FixtureOffsetUpdate(
            gCodeNumber: 28,
            offset: Point.xyz(10.0, 20.0, -5.0),
          ),
        );
        fixtureController.add(
          FixtureOffsetUpdate(
            gCodeNumber: 30,
            offset: Point.xyz(50.0, 60.0, 0.0),
          ),
        );

        await Future<void>.delayed(Duration.zero);

        expect(
          cubit.state.homePositions[MachineDestinationKind.machineHome]!.label,
          'Machine Home (G28)',
        );
        expect(
          cubit.state.homePositions[MachineDestinationKind.toolChange]!.label,
          'Tool Change (G30)',
        );
      });

      test(
        'a label edit renames existing G28 and G30 home positions',
        () async {
          fixtureController.add(
            FixtureOffsetUpdate(
              gCodeNumber: 28,
              offset: Point.xyz(10.0, 20.0, -5.0),
            ),
          );
          fixtureController.add(
            FixtureOffsetUpdate(
              gCodeNumber: 30,
              offset: Point.xyz(50.0, 60.0, 0.0),
            ),
          );

          await Future<void>.delayed(Duration.zero);

          await label({28: 'Park', 30: 'Tool Change'});

          expect(
            cubit
                .state
                .homePositions[MachineDestinationKind.machineHome]!
                .label,
            'Park',
          );
          expect(
            cubit.state.homePositions[MachineDestinationKind.toolChange]!.label,
            'Tool Change',
          );
          // Coordinates preserved
          expect(
            cubit
                .state
                .homePositions[MachineDestinationKind.machineHome]!
                .coordinates,
            Point.xyz(10.0, 20.0, -5.0),
          );
        },
      );

      test('a label renames only G28 when G30 label absent', () async {
        fixtureController.add(
          FixtureOffsetUpdate(
            gCodeNumber: 28,
            offset: Point.xyz(10.0, 20.0, -5.0),
          ),
        );
        fixtureController.add(
          FixtureOffsetUpdate(
            gCodeNumber: 30,
            offset: Point.xyz(50.0, 60.0, 0.0),
          ),
        );

        await Future<void>.delayed(Duration.zero);

        await label({28: 'Park'});

        expect(
          cubit.state.homePositions[MachineDestinationKind.machineHome]!.label,
          'Park',
        );
        expect(
          cubit.state.homePositions[MachineDestinationKind.toolChange]!.label,
          'Tool Change (G30)',
        );
      });

      test(
        'labels applied before home data — arriving positions pick up label',
        () async {
          await label({28: 'Park', 30: 'Tool Change'});

          fixtureController.add(
            FixtureOffsetUpdate(
              gCodeNumber: 28,
              offset: Point.xyz(10.0, 20.0, -5.0),
            ),
          );
          fixtureController.add(
            FixtureOffsetUpdate(
              gCodeNumber: 30,
              offset: Point.xyz(50.0, 60.0, 0.0),
            ),
          );

          await Future<void>.delayed(Duration.zero);

          expect(
            cubit
                .state
                .homePositions[MachineDestinationKind.machineHome]!
                .label,
            'Park',
          );
          expect(
            cubit.state.homePositions[MachineDestinationKind.toolChange]!.label,
            'Tool Change',
          );
        },
      );

      test(
        'a restart drops the positions and keeps the profile\'s labels',
        () async {
          await label({28: 'Park'});

          fixtureController.add(
            FixtureOffsetUpdate(
              gCodeNumber: 28,
              offset: Point.xyz(10.0, 20.0, -5.0),
            ),
          );

          await Future<void>.delayed(Duration.zero);
          expect(
            cubit
                .state
                .homePositions[MachineDestinationKind.machineHome]!
                .label,
            'Park',
          );

          await restart();
          expect(cubit.state.homePositions, isEmpty);

          // The profile owns the label, so a position reported after the
          // restart carries it.
          fixtureController.add(
            FixtureOffsetUpdate(
              gCodeNumber: 28,
              offset: Point.xyz(10.0, 20.0, -5.0),
            ),
          );

          await Future<void>.delayed(Duration.zero);
          expect(
            cubit
                .state
                .homePositions[MachineDestinationKind.machineHome]!
                .label,
            'Park',
          );
        },
      );
    });

    test('displayLabel falls back to G-code name when no label', () async {
      fixtureController.add(
        FixtureOffsetUpdate(
          gCodeNumber: 56,
          offset: Point.xyz(50.0, 25.0, 0.0),
        ),
      );

      await Future<void>.delayed(Duration.zero);

      expect(cubit.state.slots[2]!.label, isNull);
      expect(cubit.state.slots[2]!.displayLabel, 'G56');
    });
  });
}
