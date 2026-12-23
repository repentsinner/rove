import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:test/test.dart';

void main() {
  /// @spec §spec:opencore-architecture — Opencore package structure: barrel exports expose public API
  test('barrel export provides the machine status and command types', () {
    expect(MachineStatus.idle.isCommandAccepting, isTrue);
    expect(const HomingCommand(), isA<MachineCommand>());
  });
}
