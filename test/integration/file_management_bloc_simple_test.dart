import 'package:cnc_machine_domain/testing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';

import 'package:rove/di/injection.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_application/testing.dart';
import 'package:rove_domain/rove_domain.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('FileManagementBloc Simple Integration', () {
    setUpAll(() async {
      await configureOpenDependencies();
    });

    FileManagementBloc buildBloc() => FileManagementBloc(
      programDirectorySource: GetIt.instance<ProgramDirectorySource>(),
      fileManagementUseCase: GetIt.instance<FileManagementUseCase>(),
      userTasksRepository: GetIt.instance<UserTasksRepository>(),
      eventJournal: EventJournal(),
      profileRepository: GetIt.instance<ProfileRepository>(),
      link: FakeConnectionStateProvider.opened(),
    );

    test('use case and directory source are registered in DI', () {
      expect(
        GetIt.instance<FileManagementUseCase>(),
        isA<FileManagementUseCase>(),
      );
      expect(
        GetIt.instance<ProgramDirectorySource>(),
        isA<ProgramDirectorySource>(),
      );
    });

    test('starts with no selected file', () async {
      final bloc = buildBloc();

      expect(bloc.state.selectedFile, isNull);
      expect(bloc.state.isLoading, isFalse);

      await bloc.close();
    });

    test('settles its initial directory load without error', () async {
      final bloc = buildBloc();

      await expectLater(
        bloc.stream,
        emitsThrough(
          predicate<FileManagementState>((state) => state.isLoading == false),
        ),
      );

      await bloc.close();
    });
  });
}
