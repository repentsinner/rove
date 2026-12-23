/// LinuxCNC bridge (linuxcnc-ws) wire protocol: generated wire types,
/// frame parsing, and request builders.
///
/// The wire contract is the protobuf schema in
/// `proto/linuxcnc_ws.proto`; the types in
/// `src/generated/` are produced from it by `buf generate`.
library;

export 'src/bridge_message_parser.dart';
export 'src/bridge_requests.dart';
export 'src/generated/linuxcnc_ws.pb.dart';
export 'src/linuxcnc_constants.dart';
export 'src/linuxcnc_stat_view.dart';
