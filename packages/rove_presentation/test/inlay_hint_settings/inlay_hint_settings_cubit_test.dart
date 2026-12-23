import 'package:bloc_test/bloc_test.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:rove_presentation/rove_presentation.dart';
import 'package:test/test.dart';

void main() {
  group('InlayHintSettingsCubit', () {
    test('initial state is defaults', () {
      final cubit = InlayHintSettingsCubit();
      expect(cubit.state, InlayHintSettings.defaults);
      expect(cubit.state.annotationStyle, AnnotationStyle.pseudocode);
      expect(cubit.state.visibilityThreshold, VisibilityThreshold.all);
      cubit.close();
    });

    blocTest<InlayHintSettingsCubit, InlayHintSettings>(
      'setAnnotationStyle emits updated style',
      build: InlayHintSettingsCubit.new,
      act: (cubit) => cubit.setAnnotationStyle(AnnotationStyle.naturalLanguage),
      expect: () => [
        const InlayHintSettings(
          annotationStyle: AnnotationStyle.naturalLanguage,
        ),
      ],
    );

    blocTest<InlayHintSettingsCubit, InlayHintSettings>(
      'setVisibilityThreshold emits updated threshold',
      build: InlayHintSettingsCubit.new,
      act: (cubit) =>
          cubit.setVisibilityThreshold(VisibilityThreshold.rareOnly),
      expect: () => [
        const InlayHintSettings(
          visibilityThreshold: VisibilityThreshold.rareOnly,
        ),
      ],
    );

    blocTest<InlayHintSettingsCubit, InlayHintSettings>(
      'sequential changes accumulate',
      build: InlayHintSettingsCubit.new,
      act: (cubit) {
        cubit.setAnnotationStyle(AnnotationStyle.naturalLanguage);
        cubit.setVisibilityThreshold(VisibilityThreshold.moderateAndAbove);
      },
      expect: () => [
        const InlayHintSettings(
          annotationStyle: AnnotationStyle.naturalLanguage,
        ),
        const InlayHintSettings(
          annotationStyle: AnnotationStyle.naturalLanguage,
          visibilityThreshold: VisibilityThreshold.moderateAndAbove,
        ),
      ],
    );

    blocTest<InlayHintSettingsCubit, InlayHintSettings>(
      'setVisibilityThreshold to off disables all annotations',
      build: InlayHintSettingsCubit.new,
      act: (cubit) => cubit.setVisibilityThreshold(VisibilityThreshold.off),
      verify: (cubit) {
        for (final type in GCodeCommandType.values) {
          expect(cubit.state.shouldAnnotate(type), isFalse);
        }
      },
    );
  });
}
