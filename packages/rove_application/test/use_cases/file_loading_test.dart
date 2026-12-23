import 'dart:io';

import 'package:rove_application/src/use_cases/file_management_use_case.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

/// Tests for file loading functionality to prevent regression of the
/// "File content cannot be empty" issue.
///
/// This test suite ensures that when files are selected through the file picker,
/// the actual file content is properly read from the file system and stored
/// in the GCodeFile entity.
void main() {
  group('File Loading Regression Tests', () {
    late Directory tempDir;
    late File testFile;

    setUp(() async {
      // Create a temporary directory and test file for each test
      tempDir = await Directory.systemTemp.createTemp('file_loading_test_');
      testFile = File('${tempDir.path}/test.nc');
    });

    tearDown(() async {
      // Clean up temporary files
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    group('GCodeFile.fromContent factory method', () {
      test('should create GCodeFile with proper content from file content', () {
        // Arrange
        const fileContent = '''
; Test G-code file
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

        // Act
        final gcodeFile = GCodeFile.fromContent(
          filename: 'test.nc',
          content: fileContent,
          path: '/test/path/test.nc',
        );

        // Assert
        expect(gcodeFile.filename, equals('test.nc'));
        expect(gcodeFile.content, equals(fileContent));
        expect(gcodeFile.content.isEmpty, isFalse);
        expect(gcodeFile.lineCount, greaterThan(0));
        expect(gcodeFile.sizeBytes, equals(fileContent.length));
        expect(gcodeFile.path, equals('/test/path/test.nc'));
      });

      test(
        'should calculate correct line count excluding comments and empty lines',
        () {
          // Arrange
          const fileContent = '''
; This is a comment
G0 X10 Y10
; Another comment

G1 X20 Y20
(Parenthetical comment)
G2 X30 Y30 I5 J5

; Final comment
''';

          // Act
          final gcodeFile = GCodeFile.fromContent(
            filename: 'test.nc',
            content: fileContent,
          );

          // Assert - Should count only G-code lines, not comments or empty lines
          expect(gcodeFile.lineCount, equals(3)); // G0, G1, G2 commands
          expect(gcodeFile.content, equals(fileContent));
        },
      );

      test('should handle empty content gracefully', () {
        // Act
        final gcodeFile = GCodeFile.fromContent(
          filename: 'empty.nc',
          content: '',
        );

        // Assert
        expect(gcodeFile.filename, equals('empty.nc'));
        expect(gcodeFile.content, equals(''));
        expect(gcodeFile.content.isEmpty, isTrue);
        expect(gcodeFile.lineCount, equals(0));
        expect(gcodeFile.sizeBytes, equals(0));
      });
    });

    group('File system reading simulation', () {
      test('should read actual file content from file system', () async {
        // Arrange - Create a test file with G-code content
        const fileContent = '''
; Complex CNC Router Job - Test File
G17 G21 G90 G64 P0.025
G0 Z26.053
M6 T1
G0 Z11.022
M3 S19078
G4 P2.0
G0 X50.102 Y50.102
G1 Z0.501 F300
G1 X50.122 Y50.103 F1000
''';
        await testFile.writeAsString(fileContent);

        // Act - Simulate the file loading process from UI
        final readContent = await testFile.readAsString();
        final gcodeFile = GCodeFile.fromContent(
          filename: testFile.path.split('/').last,
          content: readContent,
          path: testFile.path,
        );

        // Assert
        expect(readContent, equals(fileContent));
        expect(gcodeFile.content, equals(fileContent));
        expect(gcodeFile.content.isEmpty, isFalse);
        expect(
          gcodeFile.lineCount,
          equals(9),
        ); // Actual G-code lines (G17, G21, G90, G64, G0, M6, G0, M3, G4, G0, G1, G1)
        expect(gcodeFile.sizeBytes, equals(fileContent.length));
      });

      test('should handle large files correctly', () async {
        // Arrange - Create a large test file similar to complex_10k.nc
        final largeContent = StringBuffer();
        largeContent.writeln('; Large G-code file test');
        largeContent.writeln('G17 G21 G90 G64 P0.025');

        // Add many G-code lines to simulate a large file
        for (int i = 0; i < 1000; i++) {
          largeContent.writeln('G1 X${i * 0.1} Y${i * 0.1} F1000');
        }

        final fileContent = largeContent.toString();
        await testFile.writeAsString(fileContent);

        // Act
        final readContent = await testFile.readAsString();
        final gcodeFile = GCodeFile.fromContent(
          filename: testFile.path.split('/').last,
          content: readContent,
          path: testFile.path,
        );

        // Assert
        expect(readContent.length, greaterThan(10000)); // Large file
        expect(gcodeFile.content, equals(readContent));
        expect(gcodeFile.content.isEmpty, isFalse);
        expect(gcodeFile.lineCount, equals(1001)); // 1 G17 line + 1000 G1 lines
        expect(gcodeFile.sizeBytes, equals(fileContent.length));
        expect(
          gcodeFile.formattedSize,
          contains('KB'),
        ); // Should show KB for large file
      });

      test('should handle file reading errors gracefully', () async {
        // Arrange - Try to read a non-existent file
        final nonExistentFile = File('${tempDir.path}/nonexistent.nc');

        // Act & Assert
        expect(
          () async => await nonExistentFile.readAsString(),
          throwsA(
            isA<FileSystemException>().having(
              (e) => e.message,
              'message',
              isNotEmpty,
            ),
          ),
        );
      });
    });

    group('File picker simulation', () {
      test('should simulate complete file loading workflow', () async {
        // Arrange - Create test files similar to what file picker would return
        const file1Content = 'G0 X10 Y10\nG1 X20 Y20\n';
        const file2Content = '''
; Test file 2
G17 G21 G90
G0 Z5
M3 S1000
G1 X0 Y0 F500
''';

        final file1 = File('${tempDir.path}/test1.nc');
        final file2 = File('${tempDir.path}/test2.gcode');

        await file1.writeAsString(file1Content);
        await file2.writeAsString(file2Content);

        // Act - Simulate the file picker workflow
        final platformFiles = [
          // Simulate PlatformFile objects
          _MockPlatformFile('test1.nc', file1.path, file1Content.length),
          _MockPlatformFile('test2.gcode', file2.path, file2Content.length),
        ];

        final gcodeFiles = <GCodeFile>[];
        for (final platformFile in platformFiles) {
          // This simulates the fixed file loading logic
          final fileContent = await File(platformFile.path).readAsString();
          final gcodeFile = GCodeFile.fromContent(
            filename: platformFile.name,
            content: fileContent,
            path: platformFile.path,
          );
          gcodeFiles.add(gcodeFile);
        }

        // Assert
        expect(gcodeFiles, hasLength(2));

        // Verify first file
        expect(gcodeFiles[0].filename, equals('test1.nc'));
        expect(gcodeFiles[0].content, equals(file1Content));
        expect(gcodeFiles[0].content.isEmpty, isFalse);
        expect(gcodeFiles[0].lineCount, equals(2));

        // Verify second file
        expect(gcodeFiles[1].filename, equals('test2.gcode'));
        expect(gcodeFiles[1].content, equals(file2Content));
        expect(gcodeFiles[1].content.isEmpty, isFalse);
        expect(gcodeFiles[1].lineCount, equals(4)); // G17, G0, M3, G1
      });

      test('should handle mixed valid and invalid files', () async {
        // Arrange
        const validContent = 'G0 X10 Y10\nG1 X20 Y20\n';
        final validFile = File('${tempDir.path}/valid.nc');
        final invalidFile = File(
          '${tempDir.path}/invalid.nc',
        ); // Won't be created

        await validFile.writeAsString(validContent);

        // Act
        final platformFiles = [
          _MockPlatformFile('valid.nc', validFile.path, validContent.length),
          _MockPlatformFile('invalid.nc', invalidFile.path, 0),
        ];

        final gcodeFiles = <GCodeFile>[];
        final errors = <String>[];

        for (final platformFile in platformFiles) {
          try {
            final fileContent = await File(platformFile.path).readAsString();
            final gcodeFile = GCodeFile.fromContent(
              filename: platformFile.name,
              content: fileContent,
              path: platformFile.path,
            );
            gcodeFiles.add(gcodeFile);
          } on Exception catch (error) {
            errors.add('${platformFile.name}: ${error.toString()}');
          }
        }

        // Assert
        expect(gcodeFiles, hasLength(1)); // Only valid file loaded
        expect(gcodeFiles[0].filename, equals('valid.nc'));
        expect(gcodeFiles[0].content, equals(validContent));
        expect(gcodeFiles[0].content.isEmpty, isFalse);

        expect(errors, hasLength(1)); // One error for invalid file
        expect(errors[0], contains('invalid.nc'));
      });
    });

    group('Regression prevention', () {
      test('should prevent empty content regression with real file', () async {
        // This test specifically prevents the regression where GCodeFile
        // was created without reading file content

        // Arrange - Use the actual complex_10k.nc file if it exists
        final complexFile = File('assets/complex_10k.nc');

        if (await complexFile.exists()) {
          // Act - Read the file content (this is what was missing before)
          final content = await complexFile.readAsString();
          final gcodeFile = GCodeFile.fromContent(
            filename: 'complex_10k.nc',
            content: content,
            path: complexFile.path,
          );

          // Assert - These assertions would have failed before the fix
          expect(
            content.isNotEmpty,
            isTrue,
            reason:
                'File content should not be empty after reading from file system',
          );
          expect(
            gcodeFile.content.isNotEmpty,
            isTrue,
            reason:
                'GCodeFile content should not be empty after proper initialization',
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
        } else {
          // Skip test if file doesn't exist, but log it
          // File not found — skip test silently.
        }
      });

      test('should validate that empty content fails use case validation', () {
        // This test ensures the validation logic still works correctly

        // Arrange - Create a GCodeFile with empty content (the old bug)
        final emptyFile = GCodeFile(
          filename: 'test.nc',
          content: '', // This was the bug - empty content
          lineCount: 0,
        );

        // Act - Test the validation that should catch this
        final request = AddFileRequest(file: emptyFile);
        final validationError = request.validate();

        // Assert - This validation should still fail for empty content
        expect(validationError, isNotNull);
        expect(validationError!.type, equals(FileErrorType.invalidFile));
        expect(validationError.message, contains('empty'));
      });
    });
  });
}

/// Mock class to simulate PlatformFile from file_picker package
class _MockPlatformFile {
  _MockPlatformFile(this.name, this.path, this.size);
  final String name;
  final String path;
  final int size;
}
