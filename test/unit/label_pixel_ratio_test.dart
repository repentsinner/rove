import 'package:mocktail/mocktail.dart';
import 'package:rove/app.dart';
import 'package:rove_application/rove_application.dart' show SceneManager;
import 'package:rove_rendering/rove_rendering.dart'
    show ThermionLabelTextResolver;
import 'package:test/test.dart';

class _MockSceneManager extends Mock implements SceneManager {}

void main() {
  // @spec §spec:callout-label-size — labels draw at the display's pixel
  // density, and again when the window moves to another display.
  group('applyLabelPixelRatio', () {
    late ThermionLabelTextResolver labels;
    late _MockSceneManager scene;

    setUp(() {
      labels = ThermionLabelTextResolver();
      scene = _MockSceneManager();
    });

    test('draws labels again at a new ratio', () {
      applyLabelPixelRatio(2, labels: labels, scene: scene);

      expect(labels.devicePixelRatio, 2);
      verify(scene.redrawLabels).called(1);
    });

    test('redraws nothing when the ratio is unchanged', () {
      applyLabelPixelRatio(2, labels: labels, scene: scene);
      applyLabelPixelRatio(2, labels: labels, scene: scene);

      verify(scene.redrawLabels).called(1);
    });
  });
}
