import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

void main() {
  // @spec §spec:program-library — the file list is closed to change while
  // a feature drives the machine, and while a run holds its program.
  group('ProgramLibraryPolicy.fileListMayChange', () {
    for (final mode in <ModeClassification?>[
      null,
      ...ModeClassification.values,
    ]) {
      for (final runHoldsProgram in [false, true]) {
        final expected =
            mode != ModeClassification.featureActive && !runHoldsProgram;
        test('mode $mode, run holds program $runHoldsProgram', () {
          expect(
            ProgramLibraryPolicy.fileListMayChange(
              mode: mode,
              runHoldsProgram: runHoldsProgram,
            ),
            expected,
          );
        });
      }
    }

    test('with no lifecycle only a run closes the list', () {
      expect(
        ProgramLibraryPolicy.fileListMayChange(
          mode: null,
          runHoldsProgram: false,
        ),
        isTrue,
      );
      expect(
        ProgramLibraryPolicy.fileListMayChange(
          mode: null,
          runHoldsProgram: true,
        ),
        isFalse,
      );
    });

    test('a feature driving the machine closes the list with no run', () {
      expect(
        ProgramLibraryPolicy.fileListMayChange(
          mode: ModeClassification.featureActive,
          runHoldsProgram: false,
        ),
        isFalse,
      );
    });
  });

  // @spec §spec:program-library — a listing or a fetch is used only while
  // it is the latest of its kind and the directory it read is the current
  // one.
  group('ProgramLibraryPolicy.resultStanding', () {
    const ProgramRequestSource asked = (programDirectory: '/jobs', link: 3);

    final cases =
        <
          ({
            String name,
            bool latest,
            ProgramRequestSource current,
            RequestStanding expected,
          })
        >[
          (
            name: 'the latest request under an unchanged source stands',
            latest: true,
            current: (programDirectory: '/jobs', link: 3),
            expected: RequestStanding.stands,
          ),
          (
            name: 'an older request is superseded',
            latest: false,
            current: (programDirectory: '/jobs', link: 3),
            expected: RequestStanding.superseded,
          ),
          (
            name: 'an older request is superseded whatever the source',
            latest: false,
            current: (programDirectory: '/other', link: 4),
            expected: RequestStanding.superseded,
          ),
          (
            name: 'a changed program folder outdates the latest request',
            latest: true,
            current: (programDirectory: '/other', link: 3),
            expected: RequestStanding.sourceChanged,
          ),
          (
            name: 'a cleared program folder outdates the latest request',
            latest: true,
            current: (programDirectory: null, link: 3),
            expected: RequestStanding.sourceChanged,
          ),
          (
            name: 'another link outdates the latest request',
            latest: true,
            current: (programDirectory: '/jobs', link: 4),
            expected: RequestStanding.sourceChanged,
          ),
          (
            name: 'a closed link outdates the latest request',
            latest: true,
            current: (programDirectory: '/jobs', link: null),
            expected: RequestStanding.sourceChanged,
          ),
        ];

    for (final c in cases) {
      test(c.name, () {
        expect(
          ProgramLibraryPolicy.resultStanding(
            latest: c.latest,
            asked: asked,
            current: c.current,
          ),
          c.expected,
        );
      });
    }

    test('a request made with no folder on a closed link stands while '
        'neither changes', () {
      expect(
        ProgramLibraryPolicy.resultStanding(
          latest: true,
          asked: (programDirectory: null, link: null),
          current: (programDirectory: null, link: null),
        ),
        RequestStanding.stands,
      );
    });
  });
}
