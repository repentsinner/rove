import 'dart:async';

import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_application/src/use_cases/profile_management_use_case.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

class MockProfileManagementUseCase extends Mock
    implements ProfileManagementUseCase {}

void main() {
  late MockProfileManagementUseCase mockUseCase;
  late EventJournal journal;

  final testProfile = MachineProfile(
    id: 'imported-id',
    name: 'Imported Profile',
    controllerAddress: 'ws://192.168.1.100:81',
  );

  const validProfileData = ProfileDocument(
    '{"id":"imported-id","name":"Imported Profile",'
    '"controllerAddress":"ws://192.168.1.100:81"}',
  );

  /// Creates a bloc, waits for auto-load to settle, then returns it.
  Future<ProfileManagementBloc> createSettledBloc() async {
    final bloc = ProfileManagementBloc(
      mockUseCase,
      journal,
      readLifecycle: SystemLifecycle.disconnected,
    );
    // Wait for the Future<void>.delayed(Duration.zero) auto-load to complete.
    await Future<void>.delayed(const Duration(milliseconds: 50));

    return bloc;
  }

  setUpAll(() {
    registerFallbackValue(
      UserTask(
        id: '',
        type: .error,
        source: .machineState,
        title: '',
        description: '',
        defaultAction: dismissAction,
      ),
    );
    registerFallbackValue(UserTaskSource.machineState);
    registerFallbackValue(const ProfileDocument(''));
    registerFallbackValue(<NamedDestination>[]);
    registerFallbackValue(<String, dynamic>{});
    registerFallbackValue(MachineFront.positiveY);
  });

  setUp(() {
    registerFallbackValue(const ProfileManagementEmptyResult());

    mockUseCase = MockProfileManagementUseCase();
    journal = EventJournal();
    addTearDown(journal.close);

    // Stub streams and methods used during BLoC construction.
    when(
      () => mockUseCase.profilesStream,
    ).thenAnswer((_) => const Stream.empty());
    when(
      () => mockUseCase.activeProfileStream,
    ).thenAnswer((_) => const Stream.empty());
    when(
      () => mockUseCase.loadProfiles(),
    ).thenAnswer((_) async => const ProfileManagementEmptyResult());
    // The repository the use case writes to holds no profiles.
    when(() => mockUseCase.profiles).thenReturn(const []);
    when(() => mockUseCase.activeProfile).thenReturn(null);
  });

  group('ProfileManagementImportRequested', () {
    test(
      'emits OperationInProgress then OperationSuccess on successful import',
      () async {
        // The import writes the profile to the repository, which the bloc
        // reads its profiles from.
        when(() => mockUseCase.importProfile(validProfileData)).thenAnswer((
          _,
        ) async {
          when(() => mockUseCase.profiles).thenReturn([testProfile]);
          when(() => mockUseCase.activeProfile).thenReturn(testProfile);
          return ProfileManagementSuccessResult(
            profiles: [testProfile],
            activeProfile: testProfile,
            operationMessage:
                'Profile "Imported Profile" imported successfully',
          );
        });

        final bloc = await createSettledBloc();
        final states = <ProfileManagementState>[];
        final sub = bloc.stream.listen(states.add);

        bloc.add(const ProfileManagementImportRequested(validProfileData));
        await Future<void>.delayed(const Duration(milliseconds: 50));

        expect(states, hasLength(2));
        expect(states[0], isA<ProfileManagementOperationInProgress>());
        expect(
          (states[0] as ProfileManagementOperationInProgress).operation,
          'Importing profile...',
        );
        // The outcome is an event the journal delivers, not a state.
        expect(states[1], isA<ProfileManagementLoaded>());
        expect(states[1].profiles, [testProfile]);
        final outcome = journal.state.entries.single.event;
        expect(
          outcome.summary,
          'Profile "Imported Profile" imported successfully',
        );
        expect(outcome.deliver, isTrue);
        expect(outcome.needsAttention, isFalse);

        verify(() => mockUseCase.importProfile(validProfileData)).called(1);

        await sub.cancel();
        await bloc.close();
      },
    );

    test('emits OperationInProgress then Empty when import fails with '
        'no existing profiles', () async {
      when(() => mockUseCase.importProfile(any())).thenAnswer(
        (_) async => const ProfileManagementErrorResult(
          'Failed to import profile: Invalid profile data',
        ),
      );

      final bloc = await createSettledBloc();
      final states = <ProfileManagementState>[];
      final sub = bloc.stream.listen(states.add);

      bloc.add(const ProfileManagementImportRequested(ProfileDocument('{}')));
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(states, hasLength(2));
      expect(states[0], isA<ProfileManagementOperationInProgress>());
      expect(states[1], isA<ProfileManagementEmpty>());

      await sub.cancel();
      await bloc.close();
    });

    test('emits OperationInProgress then Loaded when import fails with '
        'existing profiles', () async {
      // The repository holds an existing profile.
      when(() => mockUseCase.profiles).thenReturn([testProfile]);
      when(() => mockUseCase.activeProfile).thenReturn(testProfile);
      when(() => mockUseCase.loadProfiles()).thenAnswer(
        (_) async => ProfileManagementSuccessResult(
          profiles: [testProfile],
          activeProfile: testProfile,
        ),
      );
      when(() => mockUseCase.importProfile(any())).thenAnswer(
        (_) async =>
            const ProfileManagementErrorResult('Failed to import profile'),
      );

      final bloc = await createSettledBloc();
      // Bloc should now be in Loaded state with testProfile.
      expect(bloc.state, isA<ProfileManagementLoaded>());

      final states = <ProfileManagementState>[];
      final sub = bloc.stream.listen(states.add);

      bloc.add(const ProfileManagementImportRequested(ProfileDocument('{}')));
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(states, hasLength(2));
      expect(states[0], isA<ProfileManagementOperationInProgress>());
      expect((states[0] as ProfileManagementOperationInProgress).profiles, [
        testProfile,
      ]);
      expect(states[1], isA<ProfileManagementLoaded>());
      expect((states[1] as ProfileManagementLoaded).profiles, [testProfile]);

      await sub.cancel();
      await bloc.close();
    });

    test('emits OperationInProgress then Empty when use case throws', () async {
      when(
        () => mockUseCase.importProfile(any()),
      ).thenThrow(Exception('Repository unavailable'));

      final bloc = await createSettledBloc();
      final states = <ProfileManagementState>[];
      final sub = bloc.stream.listen(states.add);

      bloc.add(const ProfileManagementImportRequested(ProfileDocument('{}')));
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(states, hasLength(2));
      expect(states[0], isA<ProfileManagementOperationInProgress>());
      expect(states[1], isA<ProfileManagementEmpty>());

      await sub.cancel();
      await bloc.close();
    });
  });
}
