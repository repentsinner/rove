# linuxcnc_protocol

Dart library for the `linuxcnc-ws` bridge wire protocol (ProtoJSON
over WebSocket): schema-generated message types, frame parsing
(`LinuxCncMessageParser`), client request builders
(`BridgeRequests`), and typed views over the verbatim
`linuxcnc.stat` transcription.

Peer of `grblhal_protocol`: pure Dart, no Flutter or `dart:io`
imports in `lib/`.

The wire contract is the protobuf schema in
`proto/linuxcnc_ws.proto`; the types in
`lib/src/generated/` are produced from it by `buf generate` and
freshness-checked in CI (`tools/ci/proto.sh`). Cross-language
serializer conformance is asserted against the regenerated vectors
in `bridge/linuxcnc_ws/conformance/`.

`package:linuxcnc_protocol/testing.dart` provides typed
machine-state scenarios (idle, running, e-stop, unhomed, on-limit,
drained errors) for state-adapter tests.
