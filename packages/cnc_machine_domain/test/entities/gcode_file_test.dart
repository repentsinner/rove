import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:test/test.dart';

/// @spec §spec:linuxcnc-program-execution — a controller-paced run opens
/// its own copy of the program, which is the same program by its name and
/// its bytes.
void main() {
  final chosen = GCodeFile(
    filename: 'job.nc',
    content: 'G1 X1 F100\n',
    path: '/home/cnc/nc_files/job.nc',
    checksum: 'aa',
  );

  test('the copy the controller opened is the same program', () {
    final copy = GCodeFile(
      filename: 'rove/job.nc',
      content: 'G1 X1 F100\n',
      path: '/home/cnc/nc_files/rove/job.nc',
      controllerPath: '/home/cnc/nc_files/rove/job.nc',
      checksum: 'bb',
    );
    expect(chosen.isSameProgramAs(copy), isTrue);
  });

  test('other bytes under the same name are another program', () {
    final edited = GCodeFile(filename: 'job.nc', content: 'G1 X2 F100\n');
    expect(chosen.isSameProgramAs(edited), isFalse);
  });

  test('the same bytes under another name are another program', () {
    final renamed = GCodeFile(filename: 'other.nc', content: 'G1 X1 F100\n');
    expect(chosen.isSameProgramAs(renamed), isFalse);
  });
}
