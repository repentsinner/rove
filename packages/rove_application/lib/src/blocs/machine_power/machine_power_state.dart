import 'package:cnc_machine_domain/cnc_machine_domain.dart'
    show MachineCapability;
import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';

/// State of the Machine Power control (§spec:machine-enable-power-control).
///
/// The mode always reflects the live machine power state derived from the
/// capability set — never a value assumed from the last command sent
/// (mirrors §spec:linuxcnc-jog-control mode ownership). A native GUI or pendant changing power
/// under Rove moves this state on the next status report.
@immutable
sealed class MachinePowerState extends Equatable {
  const MachinePowerState();

  @override
  List<Object?> get props => [];
}

/// No machine-power capability present — the control does not render.
///
/// The state for a grblHAL machine (advertises no power capability) and
/// for any machine not yet streaming status.
final class MachinePowerUnavailable extends MachinePowerState {
  const MachinePowerUnavailable();
}

/// Machine is off or E-stop-cleared — the control offers **Enable**.
///
/// Activating it runs the single-gesture power-up (E-stop reset, then
/// machine-on).
final class MachinePowerEnable extends MachinePowerState {
  const MachinePowerEnable();
}

/// Power-up sequence in progress (E-stop reset sent, awaiting clear, then
/// machine-on). Transient; the control shows a busy affordance.
final class MachinePowerEnabling extends MachinePowerState {
  const MachinePowerEnabling();
}

/// Machine is on — the control offers **Disable** (de-energize the drives
/// without asserting E-stop).
final class MachinePowerDisable extends MachinePowerState {
  const MachinePowerDisable();
}

/// A power-up attempt did not clear E-stop within the timeout — a physical
/// E-stop holds the machine (§spec:machine-enable-power-control). The control reports that the operator
/// must release the hardware E-stop rather than failing silently. Clears
/// back to [MachinePowerEnable] once the live state shows E-stop released.
final class MachinePowerEStopBlocked extends MachinePowerState {
  const MachinePowerEStopBlocked();
}

/// Returns the power gesture the machine offers
/// (§spec:machine-enable-power-control).
///
/// [MachinePowerEnabling] shows while an Enable runs ([enabling]) and the
/// live [capabilities] still offer power-on, so a closed link or a
/// cooperative power-on ends it at once. [MachinePowerEStopBlocked] shows
/// while [eStopBlocked] reports a physical E-stop holding the machine.
/// Otherwise the capabilities decide: `canPowerOff` offers Disable,
/// `canPowerOn` offers Enable, and neither offers no gesture (grblHAL, or
/// a machine not yet streaming status).
MachinePowerState machinePowerMode({
  required bool enabling,
  required bool eStopBlocked,
  required Set<MachineCapability> capabilities,
}) {
  if (enabling && capabilities.contains(MachineCapability.canPowerOn)) {
    return const MachinePowerEnabling();
  }
  if (eStopBlocked) return const MachinePowerEStopBlocked();
  if (capabilities.contains(MachineCapability.canPowerOff)) {
    return const MachinePowerDisable();
  }
  if (capabilities.contains(MachineCapability.canPowerOn)) {
    return const MachinePowerEnable();
  }
  return const MachinePowerUnavailable();
}
