import 'package:rove_application/rove_application.dart';

/// A coordinates owner that has reported no machine position, for a test
/// whose runs read no start position.
class NoMachinePosition implements MachineCoordinatesCubit {
  @override
  MachineCoordinatesState get state => const MachineCoordinatesInitial();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
