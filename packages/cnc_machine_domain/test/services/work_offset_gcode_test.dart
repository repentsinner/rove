import 'package:cnc_machine_domain/backend_seam.dart';
import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:test/test.dart';

/// @spec §spec:work-coordinate-control — both backends zero and select a
/// work offset with the same RS274 words
void main() {
  test('zeroes the named axes in X, Y, Z order with a 1-based P word', () {
    final command = SetWorkZeroCommand(
      axes: {Axis.z, Axis.x},
      wcs: WorkCoordinateSystem.g55,
    );

    expect(WorkOffsetGcode.setWorkZero(command), 'G10 L20 P2 X0 Z0');
  });

  test('selects a work offset by its G-code name', () {
    const command = SelectWorkCoordinateSystemCommand(
      WorkCoordinateSystem(systemNumber: 6),
    );

    expect(WorkOffsetGcode.selectWcs(command), 'G59.1');
  });
}
