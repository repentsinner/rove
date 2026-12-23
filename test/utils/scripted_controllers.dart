import 'dart:convert';

import 'package:linuxcnc_protocol/linuxcnc_protocol.dart' as lcnc;
import 'package:rove_backend_grblhal/src/grblhal_initialization.dart';

import 'scripted_app.dart';

/// A grblHAL controller at rest, reduced to what a connection asks of it:
/// it answers the handshake, the initialization queries, the connect-time
/// fact queries, and every status request.
class GrblHalPeer extends ScriptedPeer {
  /// [report] is the status report the controller answers a poll with.
  GrblHalPeer(this.report);

  /// The status report the controller sends on each poll.
  final String report;

  /// The realtime status requests, `?` and grblHAL's own, and the
  /// complete-report request.
  static const Set<int> _statusRequests = {0x3f, 0x80};
  static const int _completeReportRequest = 0x87;
  static const String _ok = 'ok';

  /// The G54 origin, mid-travel, so a small program fits the envelope on
  /// every side of it.
  static const String _workOrigin = '-150.000,-100.000,-50.000';

  /// The fields a complete report adds to a plain one: the work offset,
  /// the overrides, and the homed flag.
  static const String _completeFields = '|WCO:$_workOrigin|Ov:100,100,100|H:1';

  /// The settings dump: the status report mask Rove requires, homing
  /// enabled, the spindle's top speed, the axis rates the run time
  /// estimate and the toolpath colors read, and the three axis travels the
  /// work envelope is built from.
  static const List<String> _settings = [
    '\$10=${GrblHalInitialization.statusReportMask}',
    r'$22=1',
    r'$30=24000.000',
    r'$110=5000.000',
    r'$111=5000.000',
    r'$112=1000.000',
    r'$130=300.000',
    r'$131=200.000',
    r'$132=100.000',
  ];

  static const List<String> _buildInfo = [
    '[VER:1.1f.20240101:]',
    '[OPT:VNMHSL,35,1024,3]',
  ];

  static const List<String> _offsets = [
    '[G54:$_workOrigin]',
    '[G55:0.000,0.000,0.000]',
    '[G56:0.000,0.000,0.000]',
    '[G57:0.000,0.000,0.000]',
    '[G58:0.000,0.000,0.000]',
    '[G59:0.000,0.000,0.000]',
    '[G28:0.000,0.000,0.000]',
    '[G30:0.000,0.000,0.000]',
    '[G92:0.000,0.000,0.000]',
    '[TLO:0.000]',
    '[PRB:0.000,0.000,0.000:0]',
  ];

  static const String _parserState =
      '[GC:G0 G54 G17 G21 G90 G94 G49 G98 G50 M5 M9 T0 F0 S0.]';

  static final RegExp _settingQuery = RegExp(r'^\$(\d+)$');

  /// grblHAL ends each line it sends.
  static const String _lineEnd = '\r\n';

  @override
  String frame(String message) => '$message$_lineEnd';

  String get _completeReport =>
      '${report.substring(0, report.length - 1)}$_completeFields>';

  @override
  void bytes(ScriptedSocket socket, List<int> bytes) {
    for (final byte in bytes) {
      if (_statusRequests.contains(byte)) socket.say(report);
      if (byte == _completeReportRequest) socket.say(_completeReport);
    }
  }

  @override
  void line(ScriptedSocket socket, String frame) {
    for (final line in const LineSplitter().convert(frame)) {
      final text = line.trim();
      if (text.isEmpty) continue;
      for (final reply in _answer(text)) {
        socket.say(reply);
      }
    }
  }

  List<String> _answer(String line) {
    final setting = _settingQuery.firstMatch(line);
    if (setting != null) {
      final prefix = '\$${setting.group(1)}=';
      return [..._settings.where((s) => s.startsWith(prefix)), _ok];
    }
    return switch (line) {
      r'$I' => [..._buildInfo, _ok],
      r'$$' => [..._settings, _ok],
      r'$#' => [..._offsets, _ok],
      r'$G' => [_parserState, _ok],
      _ => [_ok],
    };
  }
}

/// The LinuxCNC bridge, reduced to what a connection asks of it: it sends
/// its hello when the socket opens, agrees the protocol version, answers
/// each status request with [snapshot], and acknowledges each command.
class LinuxCncPeer extends ScriptedPeer {
  LinuxCncPeer(this.snapshot);

  /// The status snapshot the bridge answers a status request with, as wire
  /// text.
  final String snapshot;

  static const int _protocolVersion = 1;

  @override
  void opened(ScriptedSocket socket) => socket.say(
    jsonEncode(
      lcnc.BridgeHello(
        type: 'hello',
        server: 'linuxcnc-ws',
        serverVersion: '0.1.0',
        linuxcncVersion: '2.9.8',
        protocolVersions: const [_protocolVersion],
      ).toProto3Json(),
    ),
  );

  @override
  void line(ScriptedSocket socket, String frame) {
    final request = jsonDecode(frame) as Map<String, Object?>;
    switch (request['type']) {
      case 'select_version':
        socket.say(
          jsonEncode(
            lcnc.VersionSelected(
              type: 'version_selected',
              protocolVersion: _protocolVersion,
            ).toProto3Json(),
          ),
        );
      case 'status':
        socket.say(snapshot);
      case 'command':
        socket.say(
          jsonEncode({
            'type': 'command_ack',
            'command': request['name'],
            'serial': request['serial'],
          }),
        );
    }
  }
}
