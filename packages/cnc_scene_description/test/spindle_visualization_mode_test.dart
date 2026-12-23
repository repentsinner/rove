import 'package:cnc_scene_description/cnc_scene_description.dart';
import 'package:test/test.dart';

void main() {
  group('SpindleVisualizationMode', () {
    test('has three values matching programmed spindle states', () {
      expect(SpindleVisualizationMode.values, hasLength(3));
      expect(SpindleVisualizationMode.off, isNotNull);
      expect(SpindleVisualizationMode.clockwise, isNotNull);
      expect(SpindleVisualizationMode.counterClockwise, isNotNull);
    });
  });
}
