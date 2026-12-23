import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_ui/src/widgets/sidebars/app_settings.dart';

import '../helpers/fake_directory_picker.dart';
import '../helpers/mock_blocs.dart';
import '../helpers/pump_helpers.dart';

class MockAppPreferencesCubit extends MockCubit<AppPreferences>
    implements AppPreferencesCubit {}

MachineProfile _profile({String? programDirectory}) => MachineProfile(
  id: 'p1',
  name: 'Test',
  controllerAddress: 'ws://localhost:81',
  programDirectory: programDirectory,
);

ProfileManagementLoaded _loaded(MachineProfile profile) =>
    ProfileManagementLoaded(profiles: [profile], activeProfile: profile);

Future<MockProfileManagementBloc> _pump(
  WidgetTester tester,
  MachineProfile profile, {
  ProfileManagementState? state,
}) async {
  final profileBloc = MockProfileManagementBloc();
  whenListen(
    profileBloc,
    const Stream<ProfileManagementState>.empty(),
    initialState: state ?? _loaded(profile),
  );

  final prefs = MockAppPreferencesCubit();
  when(() => prefs.state).thenReturn(const AppPreferences());
  when(() => prefs.stream).thenAnswer((_) => const Stream.empty());

  await pumpWithProviders(
    tester,
    BlocProvider<AppPreferencesCubit>.value(
      value: prefs,
      child: const AppSettings(),
    ),
    profileBloc: profileBloc,
  );
  await tester.pump();
  return profileBloc;
}

void main() {
  testWidgets('renders Program Folder field with picker button', (
    tester,
  ) async {
    await _pump(tester, _profile());

    expect(find.text('Program Folder (grblHAL)'), findsOneWidget);
    expect(find.text('Choose Folder'), findsOneWidget);
  });

  testWidgets('shows "Not set" when programDirectory is null', (tester) async {
    await _pump(tester, _profile());

    expect(find.text('Not set'), findsOneWidget);
  });

  testWidgets('shows the path when programDirectory is set', (tester) async {
    await _pump(tester, _profile(programDirectory: '/home/operator/nc_files'));

    expect(find.text('/home/operator/nc_files'), findsOneWidget);
    expect(find.text('Not set'), findsNothing);
  });

  testWidgets('Choose Folder writes the picked path to the profile', (
    tester,
  ) async {
    registerFallbackValue(const ProfileManagementLoadRequested());
    useDirectoryPicker(() async => Uri.directory('/srv/nc_files'));
    final profileBloc = await _pump(tester, _profile());

    await tester.ensureVisible(find.text('Choose Folder'));
    await tester.tap(find.text('Choose Folder'));
    await tester.pump();

    final event =
        verify(() => profileBloc.add(captureAny())).captured.single
            as ProfileManagementUpdateRequested;
    expect(event.profileId, 'p1');
    expect(event.change(_profile()).programDirectory, '/srv/nc_files');
  });
}
