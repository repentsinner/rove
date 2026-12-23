import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:cnc_machine_domain/testing.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_application/src/use_cases/manage_settings_use_case.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

class MockManageSettingsUseCase extends Mock implements ManageSettingsUseCase {}

void main() {
  group('SettingsManagementCubit', () {
    late MockManageSettingsUseCase mockManageSettingsUseCase;
    late EventJournal journal;

    // Test data
    final testMetadata = <int, SettingMetadata>{
      0: const SettingMetadata(
        settingId: 0,
        groupId: 0,
        name: 'Step pulse time',
        unit: 'microseconds',
        dataType: .integer,
        format: 'int',
        minValue: 2.0,
        maxValue: 255.0,
      ),
    };

    final testGroups = <int, SettingGroup>{
      1: const SettingGroup(id: 1, parentId: 0, name: 'General'),
    };

    setUp(() {
      mockManageSettingsUseCase = MockManageSettingsUseCase();
      journal = EventJournal();
      addTearDown(journal.close);

      // Mock use case properties with default empty state
      when(() => mockManageSettingsUseCase.metadata).thenReturn({});
      when(() => mockManageSettingsUseCase.groups).thenReturn({});
      when(() => mockManageSettingsUseCase.isMetadataLoaded).thenReturn(false);
      when(() => mockManageSettingsUseCase.isGroupsLoaded).thenReturn(false);
      when(() => mockManageSettingsUseCase.errorMessage).thenReturn(null);
      when(
        () => mockManageSettingsUseCase.metadataStream,
      ).thenAnswer((_) => const Stream.empty());
      when(
        () => mockManageSettingsUseCase.groupsStream,
      ).thenAnswer((_) => const Stream.empty());
    });

    test('initial state is SettingsManagementInitial', () {
      final settingsManagementBloc = SettingsManagementCubit(
        mockManageSettingsUseCase,
        link: FakeConnectionStateProvider.opened(),
        eventJournal: journal,
      );
      expect(settingsManagementBloc.state, isA<SettingsManagementInitial>());
      settingsManagementBloc.close();
    });

    blocTest<SettingsManagementCubit, SettingsManagementState>(
      'auto-initializes and emits SettingsManagementLoaded',
      build: () => SettingsManagementCubit(
        mockManageSettingsUseCase,
        link: FakeConnectionStateProvider.opened(),
        eventJournal: journal,
      ),
      // The BLoC automatically initializes itself
      expect: () => [
        isA<SettingsManagementLoaded>()
            .having((state) => state.metadataCount, 'metadataCount', 0)
            .having((state) => state.groupsCount, 'groupsCount', 0)
            .having((state) => state.metadataLoaded, 'metadataLoaded', false)
            .having((state) => state.groupsLoaded, 'groupsLoaded', false),
      ],
    );

    /// @spec §spec:derived-state — the tables the cubit holds are keyed
    /// by the link generation
    group('on the link boundary', () {
      late FakeConnectionStateProvider link;
      late SettingsManagementCubit cubit;

      setUp(() async {
        when(() => mockManageSettingsUseCase.metadata).thenReturn(testMetadata);
        when(() => mockManageSettingsUseCase.isMetadataLoaded).thenReturn(true);
        link = FakeConnectionStateProvider.opened();
        cubit = SettingsManagementCubit(
          mockManageSettingsUseCase,
          link: link,
          eventJournal: journal,
        );
        // The cubit reads the tables on the tick after it is built.
        await Future<void>.delayed(Duration.zero);
      });

      tearDown(() => cubit.close());

      test('holds the tables while their link is open', () {
        expect(
          cubit.state,
          isA<SettingsManagementLoaded>().having(
            (state) => state.metadataCount,
            'metadataCount',
            1,
          ),
        );
      });

      test('holds none of them once the link closes', () {
        final emitted = <SettingsManagementState>[];
        final subscription = cubit.stream.listen(emitted.add);
        addTearDown(subscription.cancel);
        link.emit(const CncDisconnected());

        expect(cubit.state, isA<SettingsManagementInitial>());
        return pumpEventQueue().then((_) {
          expect(emitted.single, isA<SettingsManagementInitial>());
        });
      });

      test('holds none of them on the next link', () {
        link
          ..emit(const CncDisconnected())
          ..emit(
            const CncConnected(
              url: FakeConnectionStateProvider.openedUrl,
              machineStatus: MachineStatus.idle,
              backend: ControllerBackend.grblHal,
            ),
          );

        expect(cubit.state, isA<SettingsManagementInitial>());
      });
    });

    group('SettingsManagementRequestAllMetadata', () {
      blocTest<SettingsManagementCubit, SettingsManagementState>(
        'calls requestAllMetadata and does not emit on success',
        build: () {
          when(
            () => mockManageSettingsUseCase.requestAllMetadata(),
          ).thenAnswer((_) async => const Result.success(null));
          return SettingsManagementCubit(
            mockManageSettingsUseCase,
            link: FakeConnectionStateProvider.opened(),
            eventJournal: journal,
          );
        },
        wait: const Duration(milliseconds: 100), // Wait for auto-initialization
        act: (bloc) => bloc.requestAllMetadata(),
        // Cubit emits SettingsManagementLoaded state during successful requestAllMetadata
        expect: () => [isA<SettingsManagementLoaded>()],
        verify: (_) {
          verify(
            () => mockManageSettingsUseCase.requestAllMetadata(),
          ).called(1);
        },
      );

      blocTest<SettingsManagementCubit, SettingsManagementState>(
        'publishes a failed request and holds settings unavailable until '
        'they load',
        build: () {
          when(
            () => mockManageSettingsUseCase.requestAllMetadata(),
          ).thenAnswer((_) async => const Result.failure('Request failed'));
          return SettingsManagementCubit(
            mockManageSettingsUseCase,
            link: FakeConnectionStateProvider.opened(),
            eventJournal: journal,
          );
        },
        wait: const Duration(milliseconds: 100), // Wait for auto-initialization
        act: (bloc) => bloc.requestAllMetadata(),
        expect: () => [
          // Error state emitted first, then reactive stream triggers loaded state
          isA<SettingsManagementError>(),
          isA<SettingsManagementLoaded>(),
        ],
        verify: (_) {
          final failure = journal.state.entries.single.event;
          expect(failure.summary, 'Failed to request metadata: Request failed');
          expect(failure.needsAttention, isFalse);
        },
      );
    });

    group('SettingsManagementRequestMetadata', () {
      blocTest<SettingsManagementCubit, SettingsManagementState>(
        'calls requestMetadata successfully',
        build: () {
          when(
            () => mockManageSettingsUseCase.requestMetadata(),
          ).thenAnswer((_) async => const Result.success(null));
          return SettingsManagementCubit(
            mockManageSettingsUseCase,
            link: FakeConnectionStateProvider.opened(),
            eventJournal: journal,
          );
        },
        wait: const Duration(milliseconds: 100), // Wait for auto-initialization
        act: (bloc) => bloc.requestMetadata(),
        // Cubit emits SettingsManagementLoaded state during successful requestMetadata
        expect: () => [isA<SettingsManagementLoaded>()],
        verify: (_) {
          verify(() => mockManageSettingsUseCase.requestMetadata()).called(1);
        },
      );
    });

    group('Convenience Methods', () {
      test('requestAllMetadata adds correct event', () {
        when(
          () => mockManageSettingsUseCase.requestAllMetadata(),
        ).thenAnswer((_) async => const Result.success(null));
        final settingsManagementBloc = SettingsManagementCubit(
          mockManageSettingsUseCase,
          link: FakeConnectionStateProvider.opened(),
          eventJournal: journal,
        );
        settingsManagementBloc.requestAllMetadata();
        // This method just adds an event - the actual testing is done in the bloc tests above
        settingsManagementBloc.close();
      });
    });

    group('State Helper Methods', () {
      test('SettingsManagementLoaded helper methods work correctly', () {
        final state = SettingsManagementLoaded(
          metadata: testMetadata,
          groups: testGroups,
          metadataLoaded: true,
          groupsLoaded: true,
        );

        // Test metadata retrieval
        expect(state.getMetadata(0), equals(testMetadata[0]));
        expect(state.getMetadata(999), isNull);

        // Test group retrieval
        expect(state.getGroup(1), equals(testGroups[1]));
        expect(state.getGroup(999), isNull);

        // Test top-level groups
        expect(state.getTopLevelGroups(), hasLength(1));
        expect(state.getTopLevelGroups().first, equals(testGroups[1]));

        // Test metadata count
        expect(state.metadataCount, equals(1));
        expect(state.groupsCount, equals(1));

        // Test fully loaded status
        expect(state.isFullyLoaded, isTrue);
      });
    });

    group('transition table audit', () {
      /// @spec §spec:fsm-type-safety — Exhaustive sealed-type transition validation
      test('valid transitions from Initial', () {
        const initial = SettingsManagementInitial();
        final loaded = SettingsManagementLoaded(
          metadata: const {},
          groups: const {},
          metadataLoaded: false,
          groupsLoaded: false,
        );
        const error = SettingsManagementError();

        expect(
          SettingsManagementCubit.isValidTransition(initial, loaded),
          isTrue,
        );
        expect(
          SettingsManagementCubit.isValidTransition(initial, error),
          isTrue,
        );
        expect(
          SettingsManagementCubit.isValidTransition(initial, initial),
          isFalse,
        );
      });

      test('valid transitions from Loaded (self-transition allowed)', () {
        final loaded = SettingsManagementLoaded(
          metadata: const {},
          groups: const {},
          metadataLoaded: false,
          groupsLoaded: false,
        );
        final loaded2 = SettingsManagementLoaded(
          metadata: testMetadata,
          groups: testGroups,
          metadataLoaded: true,
          groupsLoaded: true,
        );
        const error = SettingsManagementError();
        const initial = SettingsManagementInitial();

        // Loaded -> Loaded (self-transition for updated data)
        expect(
          SettingsManagementCubit.isValidTransition(loaded, loaded2),
          isTrue,
        );
        expect(
          SettingsManagementCubit.isValidTransition(loaded, error),
          isTrue,
        );
        expect(
          SettingsManagementCubit.isValidTransition(loaded, initial),
          isFalse,
        );
      });

      test('valid transitions from Error', () {
        const error = SettingsManagementError();
        final loaded = SettingsManagementLoaded(
          metadata: const {},
          groups: const {},
          metadataLoaded: false,
          groupsLoaded: false,
        );
        const error2 = SettingsManagementError();
        const initial = SettingsManagementInitial();

        expect(
          SettingsManagementCubit.isValidTransition(error, loaded),
          isTrue,
        );
        expect(
          SettingsManagementCubit.isValidTransition(error, error2),
          isTrue,
        );
        expect(
          SettingsManagementCubit.isValidTransition(error, initial),
          isFalse,
        );
      });

      test('exhaustive source-state mapping — every state is a source', () {
        const initial = SettingsManagementInitial();
        final loaded = SettingsManagementLoaded(
          metadata: const {},
          groups: const {},
          metadataLoaded: false,
          groupsLoaded: false,
        );
        const error = SettingsManagementError();

        final allStates = <SettingsManagementState>[initial, loaded, error];

        for (final source in allStates) {
          final hasValidTarget = allStates.any(
            (target) =>
                SettingsManagementCubit.isValidTransition(source, target),
          );
          expect(
            hasValidTarget,
            isTrue,
            reason: '${source.runtimeType} must have at least one valid target',
          );
        }
      });
    });
  });
}
