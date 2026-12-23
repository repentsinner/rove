import 'package:cnc_machine_domain/backend_seam.dart';
import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:linuxcnc_protocol/linuxcnc_protocol.dart' as lcnc;

/// LinuxCNC's message plane (§spec:backend-seam).
///
/// The bridge separates the operator's traffic from the system's and
/// paces its own requests, so a message crosses the seam untouched: there
/// is nothing to hold back, attribute, or count. The plane keeps one
/// fact, the machine units of the latest status frame, which translation
/// reads for commands that carry lengths in machine units.
final class LinuxCncMessagePlane implements MessagePlane {
  /// The units of the latest status frame on the open link, keyed by its
  /// generation (§spec:derived-state). The record's scale is null when the
  /// frame carried no valid units.
  final LinkHeld<({double? millimetresPerMachineUnit})> _units;

  /// [openLinkGeneration] returns the generation of the open link, or
  /// null while the link is closed. The units are held under it.
  LinuxCncMessagePlane({required int? Function() openLinkGeneration})
    : _units = LinkHeld.keyedBy(openLinkGeneration);

  /// The bridge's frames carry no acknowledgement to attribute by order,
  /// so the plane sends no line of its own.
  @override
  void attachLink(void Function(String line) sendLine) {}

  /// A bridge frame needs no reconstruction. A status frame's units are
  /// kept for translation.
  @override
  ControllerMessage inbound(String rawMessage) {
    _noteUnits(lcnc.LinuxCncMessageParser.parse(rawMessage));
    return ControllerMessage(
      content: rawMessage,
      type: ControllerMessageType.other,
    );
  }

  /// Keeps the units [frame] reports. A status frame without valid units
  /// makes them unknown again, so a jog waits rather than guessing
  /// millimetres, which would scale an inch machine's jog 25.4 times.
  void _noteUnits(Object? frame) {
    if (frame is! lcnc.StatusSnapshot) return;
    _units.hold((
      millimetresPerMachineUnit: frame.stat.millimetresPerMachineUnit,
    ));
  }

  @override
  double? get millimetresPerMachineUnit =>
      _units.open?.millimetresPerMachineUnit;

  @override
  bool? get machineUnitsReported {
    final units = _units.open;
    if (units == null) return null;
    return units.millimetresPerMachineUnit != null;
  }

  /// Nothing to hold back or attribute: the bridge paces its own
  /// requests, and tagging its frames would leave entries that no
  /// acknowledgement ever retires.
  @override
  Future<bool> outbound(
    BackendWireCommand wire,
    MessageOrigin origin, {
    required void Function() send,
    MachineCommand? command,
  }) {
    send();

    return Future.value(true);
  }

  /// The bridge prints no start-up banner.
  @override
  int get controllerStartCount => 0;

  /// The plane holds nothing in flight, and its units leave with the link.
  @override
  void reset() {}
}
