import 'package:mocktail/mocktail.dart';
import 'package:rove_application/src/use_cases/file_management_use_case.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

class MockFileRepository extends Mock implements FileRepository {}

class MockGCodeProcessorRepository extends Mock
    implements GCodeProcessorRepository {}

void main() {
  group('FileManagementUseCase', () {
    late FileManagementUseCase useCase;
    late MockFileRepository mockFileRepository;
    late MockGCodeProcessorRepository mockGCodeProcessorRepository;
    setUpAll(() {
      registerFallbackValue(GCodeFile(filename: '', content: ''));
      registerFallbackValue(<GCodeFile>[]);
    });

    setUp(() {
      mockFileRepository = MockFileRepository();
      mockGCodeProcessorRepository = MockGCodeProcessorRepository();
      useCase = FileManagementUseCase(
        fileRepository: mockFileRepository,
        gCodeProcessorRepository: mockGCodeProcessorRepository,
      );
    });

    group('addFile', () {
      test('should successfully add valid file', () async {
        // Arrange
        final file = GCodeFile(
          filename: 'test.nc',
          content: 'G0 X10 Y10\nG1 X20 Y20',
          lineCount: 2,
        );
        final request = AddFileRequest(file: file);

        when(
          () => mockFileRepository.addFile(file),
        ).thenAnswer((_) async => true);
        when(
          () => mockFileRepository.getFileCount(),
        ).thenAnswer((_) async => 1);

        // Act
        final result = await useCase.addFile(request);

        // Assert
        expect(result.isSuccess, isTrue);
        final addResult = result.value;
        expect(addResult.fileAdded, equals(file));
        expect(addResult.totalFiles, equals(1));

        verify(() => mockFileRepository.addFile(file)).called(1);
        verify(() => mockFileRepository.getFileCount()).called(1);
      });

      test('should fail when file content is empty', () async {
        // Arrange
        final file = GCodeFile(filename: 'test.nc', content: '', lineCount: 0);
        final request = AddFileRequest(file: file);

        // Act
        final result = await useCase.addFile(request);

        // Assert
        expect(result.isFailure, isTrue);
        expect(result.error.type, equals(FileErrorType.invalidFile));
        expect(result.error.message, contains('empty'));

        verifyNever(() => mockFileRepository.addFile(any()));
      });

      test('should fail when file has no lines', () async {
        // Arrange
        final file = GCodeFile(
          filename: 'test.nc',
          content: 'G0 X10',
          lineCount: 0,
        );
        final request = AddFileRequest(file: file);

        // Act
        final result = await useCase.addFile(request);

        // Assert
        expect(result.isFailure, isTrue);
        expect(result.error.type, equals(FileErrorType.invalidFile));
        expect(result.error.message, contains('at least one line'));
      });

      test('should fail when filename is empty', () async {
        // Arrange
        final file = GCodeFile(filename: '', content: 'G0 X10', lineCount: 1);
        final request = AddFileRequest(file: file);

        // Act
        final result = await useCase.addFile(request);

        // Assert
        expect(result.isFailure, isTrue);
        expect(result.error.type, equals(FileErrorType.invalidFile));
        expect(result.error.message, contains('valid filename'));
      });

      test('should fail when repository add fails', () async {
        // Arrange
        final file = GCodeFile(
          filename: 'test.nc',
          content: 'G0 X10',
          lineCount: 1,
        );
        final request = AddFileRequest(file: file);

        when(
          () => mockFileRepository.addFile(file),
        ).thenAnswer((_) async => false);

        // Act
        final result = await useCase.addFile(request);

        // Assert
        expect(result.isFailure, isTrue);
        expect(result.error.type, equals(FileErrorType.addFailed));
        expect(result.error.message, contains('Failed to add file'));
      });
    });

    group('addMultipleFiles', () {
      test('should successfully add multiple valid files', () async {
        // Arrange
        final files = [
          GCodeFile(filename: 'test1.nc', content: 'G0 X10', lineCount: 1),
          GCodeFile(filename: 'test2.nc', content: 'G1 X20', lineCount: 1),
        ];
        final request = AddMultipleFilesRequest(files: files);

        when(
          () => mockFileRepository.addFiles(files),
        ).thenAnswer((_) async => true);
        when(
          () => mockFileRepository.getFileCount(),
        ).thenAnswer((_) async => 2);

        // Act
        final result = await useCase.addMultipleFiles(request);

        // Assert
        expect(result.isSuccess, isTrue);
        final addResult = result.value;
        expect(addResult.filesAdded, equals(files));
        expect(addResult.totalFiles, equals(2));
        expect(addResult.successCount, equals(2));
        expect(addResult.failureCount, equals(0));
        expect(addResult.errors, isEmpty);
      });

      test('should filter out invalid files and report errors', () async {
        // Arrange
        final files = [
          GCodeFile(filename: 'valid.nc', content: 'G0 X10', lineCount: 1),
          GCodeFile(
            filename: '',
            content: 'G1 X20',
            lineCount: 1,
          ), // Invalid filename
          GCodeFile(
            filename: 'empty.nc',
            content: '',
            lineCount: 0,
          ), // Empty content
        ];
        final request = AddMultipleFilesRequest(files: files);

        when(
          () => mockFileRepository.addFiles([files[0]]),
        ).thenAnswer((_) async => true);
        when(
          () => mockFileRepository.getFileCount(),
        ).thenAnswer((_) async => 1);

        // Act
        final result = await useCase.addMultipleFiles(request);

        // Assert
        expect(result.isSuccess, isTrue);
        final addResult = result.value;
        expect(addResult.filesAdded, equals([files[0]]));
        expect(addResult.successCount, equals(1));
        expect(addResult.failureCount, equals(2));
        expect(addResult.errors, hasLength(2));
      });

      test('should fail when no files provided', () async {
        // Arrange
        const request = AddMultipleFilesRequest(files: []);

        // Act
        final result = await useCase.addMultipleFiles(request);

        // Assert
        expect(result.isFailure, isTrue);
        expect(result.error.type, equals(FileErrorType.invalidFile));
        expect(result.error.message, contains('No files provided'));
      });
    });

    group('selectFile', () {
      test('should successfully select file and process it', () async {
        // Arrange
        final file = GCodeFile(
          filename: 'test.nc',
          content: 'G0 X10',
          lineCount: 1,
        );
        final request = SelectFileRequest(file: file);

        when(
          () => mockFileRepository.selectFile(file),
        ).thenAnswer((_) async => true);
        when(
          () => mockGCodeProcessorRepository.processFile(file),
        ).thenAnswer((_) async => true);

        // Act
        final result = await useCase.selectFile(request);

        // Assert
        expect(result.isSuccess, isTrue);
        final selectResult = result.value;
        expect(selectResult.selectedFile, equals(file));
        expect(selectResult, isA<SelectFileSuccess>());

        verify(() => mockFileRepository.selectFile(file)).called(1);
        verify(() => mockGCodeProcessorRepository.processFile(file)).called(1);
      });

      test('should fail when repository selection fails', () async {
        // Arrange
        final file = GCodeFile(
          filename: 'test.nc',
          content: 'G0 X10',
          lineCount: 1,
        );
        final request = SelectFileRequest(file: file);

        when(
          () => mockFileRepository.selectFile(file),
        ).thenAnswer((_) async => false);

        // Act
        final result = await useCase.selectFile(request);

        // Assert
        expect(result.isFailure, isTrue);
        expect(result.error.type, equals(FileErrorType.selectionFailed));

        verifyNever(() => mockGCodeProcessorRepository.processFile(any()));
      });

      test(
        'should succeed with processing error when processor fails',
        () async {
          // Arrange
          final file = GCodeFile(
            filename: 'test.nc',
            content: 'G0 X10',
            lineCount: 1,
          );
          final request = SelectFileRequest(file: file);

          when(
            () => mockFileRepository.selectFile(file),
          ).thenAnswer((_) async => true);
          when(
            () => mockGCodeProcessorRepository.processFile(file),
          ).thenAnswer((_) async => false);

          // Act
          final result = await useCase.selectFile(request);

          // Assert
          expect(result.isSuccess, isTrue);
          final selectResult = result.value;
          expect(selectResult.selectedFile, equals(file));
          expect(selectResult, isA<SelectFileProcessingError>());
          expect(
            (selectResult as SelectFileProcessingError).message,
            isNotEmpty,
          );
        },
      );
    });

    group('deleteFile', () {
      test('should successfully delete unselected file', () async {
        // Arrange
        final file = GCodeFile(
          filename: 'test.nc',
          content: 'G0 X10',
          lineCount: 1,
        );
        final request = DeleteFileRequest(file: file);

        when(
          () => mockFileRepository.isFileSelected(file),
        ).thenAnswer((_) async => false);
        when(
          () => mockFileRepository.removeFile(file),
        ).thenAnswer((_) async => true);
        when(
          () => mockFileRepository.getFileCount(),
        ).thenAnswer((_) async => 0);

        // Act
        final result = await useCase.deleteFile(request);

        // Assert
        expect(result.isSuccess, isTrue);
        final deleteResult = result.value;
        expect(deleteResult.deletedFile, equals(file));
        expect(deleteResult.wasSelected, isFalse);
        expect(deleteResult.processorCleared, isFalse);
        expect(deleteResult.remainingFiles, equals(0));

        verifyNever(() => mockGCodeProcessorRepository.clearCurrentFile());
      });

      test(
        'should successfully delete selected file and clear processor',
        () async {
          // Arrange
          final file = GCodeFile(
            filename: 'test.nc',
            content: 'G0 X10',
            lineCount: 1,
          );
          final request = DeleteFileRequest(file: file);

          when(
            () => mockFileRepository.isFileSelected(file),
          ).thenAnswer((_) async => true);
          when(
            () => mockFileRepository.removeFile(file),
          ).thenAnswer((_) async => true);
          when(
            () => mockFileRepository.getFileCount(),
          ).thenAnswer((_) async => 0);
          when(
            () => mockGCodeProcessorRepository.clearCurrentFile(),
          ).thenAnswer((_) async => true);

          // Act
          final result = await useCase.deleteFile(request);

          // Assert
          expect(result.isSuccess, isTrue);
          final deleteResult = result.value;
          expect(deleteResult.deletedFile, equals(file));
          expect(deleteResult.wasSelected, isTrue);
          expect(deleteResult.processorCleared, isTrue);

          verify(
            () => mockGCodeProcessorRepository.clearCurrentFile(),
          ).called(1);
        },
      );

      test('should fail when repository delete fails', () async {
        // Arrange
        final file = GCodeFile(
          filename: 'test.nc',
          content: 'G0 X10',
          lineCount: 1,
        );
        final request = DeleteFileRequest(file: file);

        when(
          () => mockFileRepository.isFileSelected(file),
        ).thenAnswer((_) async => false);
        when(
          () => mockFileRepository.removeFile(file),
        ).thenAnswer((_) async => false);

        // Act
        final result = await useCase.deleteFile(request);

        // Assert
        expect(result.isFailure, isTrue);
        expect(result.error.type, equals(FileErrorType.removeFailed));
      });
    });

    group('clearAllFiles', () {
      test('should successfully clear all files and processor', () async {
        // Arrange
        when(
          () => mockFileRepository.removeAllFiles(),
        ).thenAnswer((_) async => true);
        when(
          () => mockGCodeProcessorRepository.clearCurrentFile(),
        ).thenAnswer((_) async => true);

        // Act
        final result = await useCase.clearAllFiles();

        // Assert
        expect(result.isSuccess, isTrue);
        final clearResult = result.value;
        expect(clearResult.filesCleared, isTrue);
        expect(clearResult.processorCleared, isTrue);

        verify(() => mockFileRepository.removeAllFiles()).called(1);
        verify(() => mockGCodeProcessorRepository.clearCurrentFile()).called(1);
      });

      test('should fail when repository clear fails', () async {
        // Arrange
        when(
          () => mockFileRepository.removeAllFiles(),
        ).thenAnswer((_) async => false);

        // Act
        final result = await useCase.clearAllFiles();

        // Assert
        expect(result.isFailure, isTrue);
        expect(result.error.type, equals(FileErrorType.clearFailed));

        verifyNever(() => mockGCodeProcessorRepository.clearCurrentFile());
      });
    });

    group('clearSelection', () {
      test('should successfully clear selection and processor', () async {
        // Arrange
        when(
          () => mockFileRepository.clearSelection(),
        ).thenAnswer((_) async => true);
        when(
          () => mockGCodeProcessorRepository.clearCurrentFile(),
        ).thenAnswer((_) async => true);

        // Act
        final result = await useCase.clearSelection();

        // Assert
        expect(result.isSuccess, isTrue);
        final clearResult = result.value;
        expect(
          clearResult.filesCleared,
          isFalse,
        ); // Selection cleared, not files
        expect(clearResult.processorCleared, isTrue);

        verify(() => mockFileRepository.clearSelection()).called(1);
        verify(() => mockGCodeProcessorRepository.clearCurrentFile()).called(1);
      });

      test('should fail when repository clear selection fails', () async {
        // Arrange
        when(
          () => mockFileRepository.clearSelection(),
        ).thenAnswer((_) async => false);

        // Act
        final result = await useCase.clearSelection();

        // Assert
        expect(result.isFailure, isTrue);
        expect(result.error.type, equals(FileErrorType.clearFailed));

        verifyNever(() => mockGCodeProcessorRepository.clearCurrentFile());
      });
    });
  });
}
