import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

void main() {
  final testProfile = MachineProfile(
    id: 'test-id',
    name: 'Test Profile',
    controllerAddress: 'ws://test:81',
  );

  group('ProfileManagementBloc transition table audit', () {
    /// @spec §spec:fsm-type-safety — Exhaustive sealed-type transition validation
    test('valid transitions from Initial', () {
      const initial = ProfileManagementInitial();
      const loading = ProfileManagementLoading();
      const empty = ProfileManagementEmpty();
      final loaded = ProfileManagementLoaded(
        profiles: [testProfile],
        activeProfile: testProfile,
      );
      final opInProgress = ProfileManagementOperationInProgress(
        operation: 'test',
        profiles: [testProfile],
        activeProfile: testProfile,
      );

      expect(ProfileManagementBloc.isValidTransition(initial, loading), isTrue);
      expect(ProfileManagementBloc.isValidTransition(initial, loaded), isTrue);
      expect(ProfileManagementBloc.isValidTransition(initial, empty), isTrue);
      expect(
        ProfileManagementBloc.isValidTransition(initial, opInProgress),
        isFalse,
      );
    });

    test('valid transitions from Loading', () {
      const loading = ProfileManagementLoading();
      const empty = ProfileManagementEmpty();
      final loaded = ProfileManagementLoaded(
        profiles: [testProfile],
        activeProfile: testProfile,
      );
      const initial = ProfileManagementInitial();

      expect(ProfileManagementBloc.isValidTransition(loading, loaded), isTrue);
      expect(ProfileManagementBloc.isValidTransition(loading, empty), isTrue);
      expect(
        ProfileManagementBloc.isValidTransition(loading, initial),
        isFalse,
      );
    });

    test('valid transitions from Empty', () {
      const empty = ProfileManagementEmpty();
      const loading = ProfileManagementLoading();
      const opInProgress = ProfileManagementOperationInProgress(
        operation: 'test',
        profiles: [],
        activeProfile: null,
      );
      final loaded = ProfileManagementLoaded(
        profiles: [testProfile],
        activeProfile: testProfile,
      );

      expect(ProfileManagementBloc.isValidTransition(empty, loading), isTrue);
      expect(
        ProfileManagementBloc.isValidTransition(empty, opInProgress),
        isTrue,
      );
      expect(ProfileManagementBloc.isValidTransition(empty, loaded), isTrue);
    });

    test('valid transitions from Loaded', () {
      final loaded = ProfileManagementLoaded(
        profiles: [testProfile],
        activeProfile: testProfile,
      );
      const loading = ProfileManagementLoading();
      final opInProgress = ProfileManagementOperationInProgress(
        operation: 'test',
        profiles: [testProfile],
        activeProfile: testProfile,
      );
      final loaded2 = ProfileManagementLoaded(
        profiles: [testProfile],
        activeProfile: null,
      );
      const empty = ProfileManagementEmpty();

      expect(ProfileManagementBloc.isValidTransition(loaded, loading), isTrue);
      expect(
        ProfileManagementBloc.isValidTransition(loaded, opInProgress),
        isTrue,
      );
      expect(ProfileManagementBloc.isValidTransition(loaded, loaded2), isTrue);
      expect(ProfileManagementBloc.isValidTransition(loaded, empty), isFalse);
    });

    test('valid transitions from OperationInProgress', () {
      final opInProgress = ProfileManagementOperationInProgress(
        operation: 'test',
        profiles: [testProfile],
        activeProfile: testProfile,
      );
      final loaded = ProfileManagementLoaded(
        profiles: [testProfile],
        activeProfile: testProfile,
      );
      const empty = ProfileManagementEmpty();

      expect(
        ProfileManagementBloc.isValidTransition(opInProgress, loaded),
        isTrue,
      );
      expect(
        ProfileManagementBloc.isValidTransition(opInProgress, empty),
        isTrue,
      );
      // The repository's data changes under a running operation.
      expect(
        ProfileManagementBloc.isValidTransition(opInProgress, opInProgress),
        isTrue,
      );
    });

    test('exhaustive source-state mapping — every state is a source', () {
      const initial = ProfileManagementInitial();
      const loading = ProfileManagementLoading();
      const empty = ProfileManagementEmpty();
      final loaded = ProfileManagementLoaded(
        profiles: [testProfile],
        activeProfile: testProfile,
      );
      final opInProgress = ProfileManagementOperationInProgress(
        operation: 'test',
        profiles: [testProfile],
        activeProfile: testProfile,
      );

      final allStates = <ProfileManagementState>[
        initial,
        loading,
        empty,
        loaded,
        opInProgress,
      ];

      for (final source in allStates) {
        final hasValidTarget = allStates.any(
          (target) => ProfileManagementBloc.isValidTransition(source, target),
        );
        expect(
          hasValidTarget,
          isTrue,
          reason: '${source.runtimeType} must have at least one valid target',
        );
      }
    });
  });
}
