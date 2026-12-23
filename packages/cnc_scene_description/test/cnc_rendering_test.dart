import 'package:cnc_scene_description/cnc_scene_description.dart';
import 'package:test/test.dart';

void main() {
  test('barrel export exposes CncSceneDescription', () {
    const description = CncSceneDescription();
    expect(description.staticCategory, isNull);
  });

  test('barrel export exposes LineCategory enum', () {
    expect(LineCategory.values, isNotEmpty);
  });

  test('the CNC convention is Z-up and right-handed', () {
    expect(cncConvention.up, SpatialAxis.z);
    expect(cncConvention.handedness, Handedness.right);
  });

  test('barrel export exposes SceneLayoutConstants', () {
    expect(SceneLayoutConstants.axisLength, 50.0);
  });
}
