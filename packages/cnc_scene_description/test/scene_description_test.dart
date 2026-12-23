import 'package:cnc_scene_description/cnc_scene_description.dart';
import 'package:tech_vis_renderer/tech_vis_renderer.dart';
import 'package:test/test.dart';

void main() {
  /// @spec §spec:reference-frame-transforms — each category declares the frame its geometry is built in
  group('CncSceneDescription.frameOf', () {
    test('the program and its envelope are in program coordinates', () {
      expect(
        CncSceneDescription.frameOf(CncSceneDescription.gcodeCategoryName),
        CategoryFrame.program,
      );
      expect(
        CncSceneDescription.frameOf(
          CncSceneDescription.jobEnvelopeCategoryName,
        ),
        CategoryFrame.program,
      );
    });

    test('a frame-signature toolpath is placed by its signature', () {
      expect(
        CncSceneDescription.frameOf('gcode:w,w,s'),
        CategoryFrame.signature,
      );
    });

    test('the description lists the toolpath of each frame signature', () {
      const signed = SceneCategory(name: 'gcode:w,w,s', elements: []);

      expect(
        const CncSceneDescription(
          gcodeSignatureCategories: {'gcode:w,w,s': signed},
        ).allCategories.map((entry) => entry.key),
        contains('gcode:w,w,s'),
      );
    });

    test(
      'the tool indicator and its rotation streaks are in tool coordinates',
      () {
        expect(
          CncSceneDescription.frameOf(CncSceneDescription.toolCategoryName),
          CategoryFrame.tool,
        );
        expect(
          CncSceneDescription.frameOf(
            CncSceneDescription.spindleStreakCategoryName(3),
          ),
          CategoryFrame.tool,
        );
      },
    );

    test('every other category is in machine coordinates', () {
      for (final MapEntry(key: name)
          in const CncSceneDescription().allCategories) {
        if (name == CncSceneDescription.gcodeCategoryName ||
            name == CncSceneDescription.jobEnvelopeCategoryName ||
            name == CncSceneDescription.toolCategoryName) {
          continue;
        }
        expect(CncSceneDescription.frameOf(name), CategoryFrame.machine);
      }
    });

    test('every category the description names has a frame', () {
      expect(
        [
          for (final MapEntry(key: name)
              in const CncSceneDescription().allCategories)
            name,
        ],
        [
          CncSceneDescription.staticCategoryName,
          CncSceneDescription.gcodeCategoryName,
          CncSceneDescription.gcodeMachineCategoryName,
          CncSceneDescription.gcodeSpanCategoryName,
          CncSceneDescription.jobEnvelopeCategoryName,
          CncSceneDescription.homeReturnCategoryName,
          CncSceneDescription.machineCategoryName,
          CncSceneDescription.routesCategoryName,
          CncSceneDescription.workOriginCategoryName,
          CncSceneDescription.backgroundCategoryName,
          CncSceneDescription.toolCategoryName,
        ],
      );
    });

    test('lists the categories built in a frame', () {
      expect(CncSceneDescription.categoriesIn(CategoryFrame.program), [
        CncSceneDescription.gcodeCategoryName,
        CncSceneDescription.jobEnvelopeCategoryName,
      ]);
      expect(CncSceneDescription.categoriesIn(CategoryFrame.tool), [
        CncSceneDescription.toolCategoryName,
      ]);
    });

    test('a category the description does not name has no frame', () {
      expect(
        () => CncSceneDescription.frameOf('overlay'),
        throwsA(isA<AssertionError>()),
      );
    });
  });
}
