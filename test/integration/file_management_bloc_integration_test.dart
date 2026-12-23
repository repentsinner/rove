import 'package:cnc_machine_domain/testing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';

import 'package:rove/di/injection.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_application/testing.dart';
import 'package:rove_domain/rove_domain.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('FileManagementBloc Integration Tests', () {
    late FileManagementBloc bloc;

    setUpAll(() async {
      // Initialize dependency injection
      await configureOpenDependencies();
    });

    setUp(() {
      // Construct the directory-backed bloc from the DI-wired dependencies so
      // the test proves the program-directory seam (§spec:program-library) is
      // registered end to end.
      bloc = FileManagementBloc(
        programDirectorySource: GetIt.instance<ProgramDirectorySource>(),
        fileManagementUseCase: GetIt.instance<FileManagementUseCase>(),
        userTasksRepository: GetIt.instance<UserTasksRepository>(),
        eventJournal: EventJournal(),
        profileRepository: GetIt.instance<ProfileRepository>(),
        link: FakeConnectionStateProvider.opened(),
      );
    });

    tearDown(() async {
      await bloc.close();
    });

    test('should be properly registered in DI container', () {
      expect(bloc, isNotNull);
      expect(bloc, isA<FileManagementBloc>());
    });

    test('loads a directory listing on construction', () async {
      // The bloc fires an initial FileManagementLoadDirectory; with no active
      // profile program directory and no connection, the listing settles to a
      // non-loading state without throwing.
      await expectLater(
        bloc.stream,
        emitsThrough(
          predicate<FileManagementState>((state) => state.isLoading == false),
        ),
      );

      expect(bloc.state.selectedFile, isNull);
    });
  });
}
