import 'package:cnc_machine_domain/cnc_machine_domain.dart';

/// LinuxCNC needs no initialization sequence (§spec:first-vertical-slice):
/// a LinuxCNC connection learns envelope, offsets, and state from the
/// status snapshots themselves, so it is ready as soon as it connects.
class LinuxCncInitializer implements ControllerInitializer {
  const LinuxCncInitializer();

  @override
  ControllerBackend get backend => ControllerBackend.linuxCnc;

  @override
  ControllerInitialization start({
    required MachineStatus initialStatus,
    required void Function() onProgress,
  }) => const _CompletedInitialization();
}

class _CompletedInitialization implements ControllerInitialization {
  const _CompletedInitialization();

  @override
  bool get isComplete => true;

  @override
  bool get isCommandGated => false;

  @override
  void dispose() {}
}
