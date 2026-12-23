import 'package:cnc_machine_domain/backend_seam.dart';
import 'package:rove_domain/rove_domain.dart';

import 'controller_backend_drivers.dart';

/// Owns a link from the moment its transport opens until a backend
/// identifies the peer (§spec:backend-detection).
///
/// The probe sends each driver's identification prompt and nothing of
/// its own, and gives every frame it reads to the fingerprint of each
/// driver. It holds no framing and no backend: each fingerprint frames
/// what it is given by its own protocol.
class LinkProbe {
  /// Builds one fingerprint per driver, for this probe alone.
  LinkProbe(ControllerBackendDrivers drivers)
    : _candidates = [
        for (final driver in drivers.all)
          (driver: driver, fingerprint: driver.fingerprint()),
      ];

  final List<({ControllerBackendDriver driver, BackendFingerprint fingerprint})>
  _candidates;

  /// Whether the peer has sent anything. A peer that talks and is not
  /// identified is a controller this client cannot use, which the
  /// connection reports apart from silence.
  bool get sawTraffic => _sawTraffic;
  bool _sawTraffic = false;

  /// Sends every driver's prompt on [transport]. A controller that is
  /// already running may stay silent until asked.
  void prompt(TransportService transport) {
    for (final (:driver, fingerprint: _) in _candidates) {
      switch (driver.identificationPrompt) {
        case BinaryWireCommand(:final bytes):
          transport.sendRawBytes(bytes);
        case TextWireCommand(:final text):
          transport.sendMessage(text);
        case null:
          break;
      }
    }
  }

  /// Gives [frame] to every fingerprint, and returns what they made of
  /// it.
  ///
  /// Every fingerprint reads every frame, whatever another made of it, so
  /// each keeps the framing of all the link has carried.
  ProbeReading read(String frame) {
    if (frame.trim().isNotEmpty) _sawTraffic = true;

    ProbeIdentified? identified;
    var identifications = 0;
    for (final (:driver, :fingerprint) in _candidates) {
      final identification = fingerprint.read(frame);
      if (identification == null) continue;
      identifications++;
      identified = ProbeIdentified(driver, identification);
    }

    return switch (identifications) {
      0 => const ProbeUnidentified(),
      1 => identified!,
      _ => const ProbeAmbiguous(),
    };
  }
}

/// What a probe made of one frame.
sealed class ProbeReading {
  const ProbeReading();
}

/// No fingerprint has identified the peer yet.
final class ProbeUnidentified extends ProbeReading {
  const ProbeUnidentified();
}

/// One fingerprint identified the peer as its backend's controller.
final class ProbeIdentified extends ProbeReading {
  const ProbeIdentified(this.driver, this.identification);

  /// The driver whose fingerprint identified the peer.
  final ControllerBackendDriver driver;

  final BackendIdentification identification;
}

/// More than one fingerprint identified the peer on the same frame, so
/// no backend can be given the link.
final class ProbeAmbiguous extends ProbeReading {
  const ProbeAmbiguous();
}
