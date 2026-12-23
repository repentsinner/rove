import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_ui/src/widgets/sidebars/explorer.dart';

import '../helpers/mock_blocs.dart';
import '../helpers/pump_helpers.dart';

MachineProfile _profile({String? programDirectory}) => MachineProfile(
  id: 'p1',
  name: 'Test',
  controllerAddress: 'ws://localhost:81',
  programDirectory: programDirectory,
);

ProfileManagementLoaded _loaded(MachineProfile profile) =>
    ProfileManagementLoaded(profiles: [profile], activeProfile: profile);

Future<MockFileManagementBloc> _pump(
  WidgetTester tester, {
  required FileManagementState fileState,
  ProfileManagementState? profileState,
}) async {
  final fileBloc = MockFileManagementBloc();
  when(() => fileBloc.state).thenReturn(fileState);
  when(() => fileBloc.stream).thenAnswer((_) => const Stream.empty());

  final profileBloc = MockProfileManagementBloc();
  final ps = profileState ?? _loaded(_profile());
  when(() => profileBloc.state).thenReturn(ps);
  whenListen(
    profileBloc,
    const Stream<ProfileManagementState>.empty(),
    initialState: ps,
  );

  await pumpWithProviders(
    tester,
    const Explorer(),
    fileManagementBloc: fileBloc,
    profileBloc: profileBloc,
  );
  await tester.pump();
  return fileBloc;
}

void main() {
  group('Explorer', () {
    setUpAll(() {
      registerFallbackValue(const FileManagementLoadDirectory());
    });

    testWidgets('renders Open Folder placeholder when directory unset', (
      tester,
    ) async {
      await _pump(tester, fileState: FileManagementState(directoryUnset: true));

      expect(find.text('Open Folder'), findsOneWidget);
    });

    testWidgets('asks for a connection before one is open', (tester) async {
      await _pump(
        tester,
        fileState: FileManagementState(directoryAwaitingConnection: true),
      );

      expect(find.text('Not connected'), findsOneWidget);
      expect(find.text('Connect to browse programs'), findsOneWidget);
      expect(find.text('Open Folder'), findsNothing);
      expect(find.byTooltip('Refresh'), findsNothing);
    });

    testWidgets('header is named after the program folder, not "Explorer" '
        '(§spec:program-library)', (tester) async {
      await _pump(
        tester,
        fileState: FileManagementState(
          directoryRoot: '/home/cnc/nc_files',
          entries: const [ProgramDirectoryEntry(path: 'sample.nc', size: 20)],
        ),
      );

      // The section is named for the folder, rendered in the host's
      // casing, not a redundant "Explorer".
      expect(find.text('nc_files'), findsOneWidget);
      expect(find.text('Explorer'), findsNothing);
    });

    testWidgets('header shows "No folder opened" when no folder is set '
        '(VS Code idiom, never a second "Explorer")', (tester) async {
      await _pump(tester, fileState: FileManagementState(directoryUnset: true));

      expect(find.text('No folder opened'), findsOneWidget);
      expect(find.text('Explorer'), findsNothing);
    });

    testWidgets('Open Folder action is enabled with an active profile', (
      tester,
    ) async {
      await _pump(tester, fileState: FileManagementState(directoryUnset: true));

      final button = tester.widget<TextButton>(
        find.ancestor(
          of: find.text('Open Folder'),
          matching: find.byType(TextButton),
        ),
      );
      expect(button.onPressed, isNotNull);
    });

    testWidgets('renders a tree of folders and files for nested entries', (
      tester,
    ) async {
      await _pump(
        tester,
        fileState: FileManagementState(
          entries: const [
            ProgramDirectoryEntry(path: 'sub/part.ngc', size: 10),
            ProgramDirectoryEntry(path: 'root.nc', size: 20),
          ],
        ),
      );

      // The folder node and both files appear.
      expect(find.text('sub'), findsOneWidget);
      expect(find.text('part.ngc'), findsOneWidget);
      expect(find.text('root.nc'), findsOneWidget);
    });

    testWidgets('tapping a file entry dispatches FileManagementSelectEntry', (
      tester,
    ) async {
      const entry = ProgramDirectoryEntry(path: 'root.nc', size: 20);
      final fileBloc = await _pump(
        tester,
        fileState: FileManagementState(entries: const [entry]),
      );

      await tester.tap(find.text('root.nc'));
      await tester.pump();

      verify(
        () => fileBloc.add(const FileManagementSelectEntry(entry)),
      ).called(1);
    });

    /// @spec §spec:program-library — a run holds its program until it ends
    testWidgets('a file entry dispatches nothing while files are locked', (
      tester,
    ) async {
      const entry = ProgramDirectoryEntry(path: 'root.nc', size: 20);
      final fileBloc = await _pump(
        tester,
        fileState: FileManagementState(
          entries: const [entry],
          canModifyFileList: false,
        ),
      );

      await tester.tap(find.text('root.nc'));
      await tester.pump();

      verifyNever(() => fileBloc.add(any()));
    });

    testWidgets('configured-but-empty folder shows empty message + actions', (
      tester,
    ) async {
      await _pump(tester, fileState: FileManagementState());

      // Distinct empty-folder message (not the Open-Folder placeholder).
      expect(find.text('Open Folder'), findsNothing);
      expect(find.textContaining('empty', findRichText: true), findsWidgets);

      // Header switch-folder + refresh actions present.
      expect(find.byTooltip('Switch folder'), findsOneWidget);
      expect(find.byTooltip('Refresh'), findsOneWidget);
    });

    testWidgets('header switch-folder + refresh shown when directory set', (
      tester,
    ) async {
      await _pump(
        tester,
        fileState: FileManagementState(
          entries: const [ProgramDirectoryEntry(path: 'root.nc', size: 20)],
        ),
      );

      expect(find.byTooltip('Switch folder'), findsOneWidget);
      expect(find.byTooltip('Refresh'), findsOneWidget);
    });

    testWidgets('controller-owned directory hides switch-folder, keeps refresh '
        '(LinuxCNC, §spec:program-library)', (tester) async {
      await _pump(
        tester,
        fileState: FileManagementState(
          entries: const [ProgramDirectoryEntry(path: 'sample.nc', size: 20)],
          directoryOperatorSettable: false,
        ),
      );

      // LinuxCNC nc_files is not repointed from Rove — no switch-folder.
      expect(find.byTooltip('Switch folder'), findsNothing);
      expect(find.byTooltip('Refresh'), findsOneWidget);
    });

    testWidgets('refresh action dispatches FileManagementLoadDirectory', (
      tester,
    ) async {
      final fileBloc = await _pump(
        tester,
        fileState: FileManagementState(
          entries: const [ProgramDirectoryEntry(path: 'root.nc', size: 20)],
        ),
      );

      await tester.tap(find.byTooltip('Refresh'));
      await tester.pump();

      verify(() => fileBloc.add(const FileManagementLoadDirectory())).called(1);
    });

    testWidgets('selected file is highlighted', (tester) async {
      await _pump(
        tester,
        fileState: FileManagementState(
          entries: const [ProgramDirectoryEntry(path: 'root.nc', size: 20)],
          selectedFile: GCodeFile(filename: 'root.nc', path: 'root.nc'),
        ),
      );

      // The selected file row renders with bold weight.
      final textWidget = tester.widget<Text>(find.text('root.nc'));
      expect(textWidget.style?.fontWeight, FontWeight.w600);
    });
  });
}
