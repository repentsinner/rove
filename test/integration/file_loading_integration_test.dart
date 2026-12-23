import 'dart:io';
import 'package:flutter_test/flutter_test.dart';

import 'package:mocktail/mocktail.dart';

import 'package:rove_application/rove_application.dart';
import 'package:rove_application/testing.dart';
import 'package:rove_domain/rove_domain.dart';

/// Integration tests for the complete file loading workflow.
///
/// These tests ensure that the file loading fix prevents the regression
/// of the "File content cannot be empty" error by testing the complete
/// workflow from file system reading to use case validation.
class MockFileRepository extends Mock implements FileRepository {}

class MockGCodeProcessorRepository extends Mock
    implements GCodeProcessorRepository {}

void main() {
  group('File Loading Integration Tests', () {
    late FileManagementUseCase useCase;
    late MockFileRepository mockFileRepository;
    late MockGCodeProcessorRepository mockGCodeProcessorRepository;
    late Directory tempDir;
    setUpAll(() {
      registerFallbackValue(GCodeFile(filename: '', content: ''));
      registerFallbackValue(<GCodeFile>[]);
    });

    setUp(() async {
      mockFileRepository = MockFileRepository();
      mockGCodeProcessorRepository = MockGCodeProcessorRepository();
      useCase = FileManagementUseCase(
        fileRepository: mockFileRepository,
        gCodeProcessorRepository: mockGCodeProcessorRepository,
      );

      // Create temporary directory for test files
      tempDir = await Directory.systemTemp.createTemp(
        'file_loading_integration_',
      );
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test(
      'should successfully load and validate file with content from file system',
      () async {
        // Arrange - Create a test file with G-code content
        const fileContent = '''
; Test G-code file for integration test
G17 G21 G90 G64 P0.025
G0 Z26.053
M6 T1
G0 Z11.022
M3 S19078
G4 P2.0
G0 X50.102 Y50.102
G1 Z0.501 F300
G1 X50.122 Y50.103 F1000
G1 X50.142 Y50.107
''';

        final testFile = File('${tempDir.path}/integration_test.nc');
        await testFile.writeAsString(fileContent);

        // Mock repository responses
        when(
          () => mockFileRepository.addFile(any()),
        ).thenAnswer((_) async => true);
        when(
          () => mockFileRepository.getFileCount(),
        ).thenAnswer((_) async => 1);

        // Act - Simulate the complete file loading workflow
        // 1. Read file content from file system (this was missing before the fix)
        final readContent = await testFile.readAsString();

        // 2. Create GCodeFile with proper content
        final gcodeFile = GCodeFile.fromContent(
          filename: testFile.path.split('/').last,
          content: readContent,
          path: testFile.path,
        );

        // 3. Add file through use case (this would have failed before the fix)
        final request = AddFileRequest(file: gcodeFile);
        final result = await useCase.addFile(request);

        // Assert
        expect(
          result.isSuccess,
          isTrue,
          reason: 'File loading should succeed when content is properly read',
        );
        expect(gcodeFile.content, equals(fileContent));
        expect(
          gcodeFile.content.isEmpty,
          isFalse,
          reason:
              'File content should not be empty after reading from file system',
        );
        expect(
          gcodeFile.lineCount,
          equals(10),
          reason: 'Should count G-code lines correctly',
        );

        // Verify the use case validation passed
        final addResult = result.value;
        expect(addResult.fileAdded, equals(gcodeFile));
        expect(addResult.totalFiles, equals(1));

        verify(() => mockFileRepository.addFile(gcodeFile)).called(1);
      },
    );

    test('should handle large file loading correctly', () async {
      // Arrange - Create a large file similar to complex_10k.nc
      final largeContent = StringBuffer();
      largeContent.writeln('; Large G-code file integration test');
      largeContent.writeln('G17 G21 G90 G64 P0.025');
      largeContent.writeln('G0 Z26.053');

      // Add many G-code lines
      for (int i = 0; i < 5000; i++) {
        largeContent.writeln('G1 X${i * 0.01} Y${i * 0.01} F1000');
      }

      final fileContent = largeContent.toString();
      final testFile = File('${tempDir.path}/large_test.nc');
      await testFile.writeAsString(fileContent);

      // Mock repository responses
      when(
        () => mockFileRepository.addFile(any()),
      ).thenAnswer((_) async => true);
      when(() => mockFileRepository.getFileCount()).thenAnswer((_) async => 1);

      // Act - Load large file
      final readContent = await testFile.readAsString();
      final gcodeFile = GCodeFile.fromContent(
        filename: testFile.path.split('/').last,
        content: readContent,
        path: testFile.path,
      );

      final request = AddFileRequest(file: gcodeFile);
      final result = await useCase.addFile(request);

      // Assert
      expect(result.isSuccess, isTrue);
      expect(
        gcodeFile.content.length,
        greaterThan(100000),
        reason: 'Large file should have substantial content',
      );
      expect(
        gcodeFile.lineCount,
        equals(
          5002,
        ), // 2 header lines (G17 G21 G90 G64 P0.025 counts as 1, G0 Z26.053) + 5000 G1 lines
        reason: 'Should count all G-code lines in large file',
      );
      expect(gcodeFile.content.isEmpty, isFalse);
    });

    test('should demonstrate the regression that was fixed', () async {
      // This test shows what would have happened before the fix

      // Arrange - Create a GCodeFile WITHOUT reading file content (the old bug)
      final testFile = File('${tempDir.path}/regression_test.nc');
      await testFile.writeAsString('G0 X10 Y10\nG1 X20 Y20\n');

      // Simulate the OLD behavior (creating GCodeFile without content)
      final buggyGCodeFile = GCodeFile(
        filename: testFile.path.split('/').last,
        path: testFile.path,
        sizeBytes: await testFile.length(),
        // NOTE: content is NOT set, so it defaults to empty string
      );

      // Act - Try to add the file with empty content
      final request = AddFileRequest(file: buggyGCodeFile);
      final result = await useCase.addFile(request);

      // Assert - This should fail due to empty content validation
      expect(
        result.isFailure,
        isTrue,
        reason: 'Should fail when file content is empty (the old bug)',
      );
      expect(result.error.type, equals(FileErrorType.invalidFile));
      expect(
        result.error.message,
        contains('empty'),
        reason: 'Should specifically mention empty content',
      );

      // Verify repository was never called due to validation failure
      verifyNever(() => mockFileRepository.addFile(any()));
    });

    test('should handle multiple files with mixed content correctly', () async {
      // Arrange - Create multiple test files
      final file1 = File('${tempDir.path}/test1.nc');
      final file2 = File('${tempDir.path}/test2.gcode');
      final file3 = File('${tempDir.path}/empty.nc');

      const content1 = 'G0 X10 Y10\nG1 X20 Y20\n';
      const content2 = '; Test file 2\nG17 G21 G90\nG0 Z5\n';
      const content3 = ''; // Empty file

      await file1.writeAsString(content1);
      await file2.writeAsString(content2);
      await file3.writeAsString(content3);

      // Mock repository responses
      when(
        () => mockFileRepository.addFiles(any()),
      ).thenAnswer((_) async => true);
      when(() => mockFileRepository.getFileCount()).thenAnswer((_) async => 2);

      // Act - Load multiple files with proper content reading
      final files = [file1, file2, file3];
      final gcodeFiles = <GCodeFile>[];

      for (final file in files) {
        final content = await file.readAsString();
        final gcodeFile = GCodeFile.fromContent(
          filename: file.path.split('/').last,
          content: content,
          path: file.path,
        );
        gcodeFiles.add(gcodeFile);
      }

      final request = AddMultipleFilesRequest(files: gcodeFiles);
      final result = await useCase.addMultipleFiles(request);

      // Assert
      expect(result.isSuccess, isTrue);
      final addResult = result.value;

      // Should have 2 valid files (file1 and file2), empty file should be filtered out
      expect(addResult.successCount, equals(2));
      expect(
        addResult.failureCount,
        equals(1),
      ); // empty.nc should fail validation
      expect(addResult.errors, hasLength(1));
      expect(addResult.errors[0], contains('empty.nc'));

      // Verify the valid files have proper content
      final validFiles = addResult.filesAdded;
      expect(validFiles, hasLength(2));
      expect(validFiles[0].content, equals(content1));
      expect(validFiles[1].content, equals(content2));
      expect(validFiles.every((file) => file.content.isNotEmpty), isTrue);
    });

    test('should work with actual complex_10k.nc file if available', () async {
      // Test with the real file that was causing the issue
      final complexFile = File('assets/complex_10k.nc');

      if (await complexFile.exists()) {
        // Mock repository responses
        when(
          () => mockFileRepository.addFile(any()),
        ).thenAnswer((_) async => true);
        when(
          () => mockFileRepository.getFileCount(),
        ).thenAnswer((_) async => 1);

        // Act - Load the actual complex file
        final content = await complexFile.readAsString();
        final gcodeFile = GCodeFile.fromContent(
          filename: 'complex_10k.nc',
          content: content,
          path: complexFile.path,
        );

        final request = AddFileRequest(file: gcodeFile);
        final result = await useCase.addFile(request);

        // Assert
        expect(
          result.isSuccess,
          isTrue,
          reason: 'complex_10k.nc should load successfully with the fix',
        );
        expect(
          gcodeFile.content.length,
          greaterThan(100000),
          reason: 'complex_10k.nc should be a large file',
        );
        expect(
          gcodeFile.lineCount,
          greaterThan(1000),
          reason: 'complex_10k.nc should have many G-code lines',
        );
        expect(
          gcodeFile.content.isEmpty,
          isFalse,
          reason: 'complex_10k.nc content should not be empty',
        );

        verify(() => mockFileRepository.addFile(gcodeFile)).called(1);
      } else {
        // Skip test if file doesn't exist
        print('Skipping complex_10k.nc integration test - file not found');
      }
    });
  });
}
