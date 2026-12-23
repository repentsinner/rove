import 'package:flutter_test/flutter_test.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_infrastructure/src/repositories/file_repository_impl.dart';

void main() {
  late FileRepositoryImpl repository;

  setUp(() => repository = FileRepositoryImpl());

  group('selectFile (§spec:program-library)', () {
    test('adopts and selects a file that was never added', () async {
      // The directory-backed Explorer fetches and selects in one step, so the
      // file is not pre-added; selectFile must still succeed (regression: the
      // old contract rejected files not in the managed list).
      final file = GCodeFile(filename: 'sample.nc', content: 'G0 X10');

      final selected = await repository.selectFile(file);

      expect(selected, isTrue);
      expect(await repository.getSelectedFile(), file);
      expect(await repository.getFiles(), contains(file));
    });

    test(
      'replaces a stale same-name copy with the freshly-fetched file',
      () async {
        final stale = GCodeFile(filename: 'job.nc', content: 'G0 X0');
        final fresh = GCodeFile(filename: 'job.nc', content: 'G0 X99');
        await repository.addFile(stale);

        final selected = await repository.selectFile(fresh);

        expect(selected, isTrue);
        expect(await repository.getSelectedFile(), fresh);
        final files = await repository.getFiles();
        expect(files.where((f) => f.filename == 'job.nc'), hasLength(1));
        expect(files.single.content, 'G0 X99');
      },
    );
  });
}
