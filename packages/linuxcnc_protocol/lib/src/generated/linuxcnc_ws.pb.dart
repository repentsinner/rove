// This is a generated file - do not edit.
//
// Generated from linuxcnc_ws.proto.

// @dart = 3.3

// ignore_for_file: annotate_overrides, camel_case_types, comment_references
// ignore_for_file: constant_identifier_names
// ignore_for_file: curly_braces_in_flow_control_structures
// ignore_for_file: deprecated_member_use_from_same_package, library_prefixes
// ignore_for_file: non_constant_identifier_names, prefer_relative_imports

import 'dart:core' as $core;

import 'package:fixnum/fixnum.dart' as $fixnum;
import 'package:protobuf/protobuf.dart' as $pb;
import 'package:protobuf/well_known_types/google/protobuf/struct.pb.dart' as $0;

export 'package:protobuf/protobuf.dart' show GeneratedMessageGenericExtensions;

/// Unsolicited identification sent on connect. Identifies the backend
/// so a client can route the connection, and carries the protocol versions
/// the bridge supports; the client must select one before any other
/// traffic.
class BridgeHello extends $pb.GeneratedMessage {
  factory BridgeHello({
    $core.String? type,
    $core.String? server,
    $core.String? serverVersion,
    $core.String? linuxcncVersion,
    $core.Iterable<$core.int>? protocolVersions,
  }) {
    final result = BridgeHello._();
    if (type != null) result.type = type;
    if (server != null) result.server = server;
    if (serverVersion != null) result.serverVersion = serverVersion;
    if (linuxcncVersion != null) result.linuxcncVersion = linuxcncVersion;
    if (protocolVersions != null)
      result.protocolVersions.addAll(protocolVersions);
    return result;
  }

  BridgeHello._();

  factory BridgeHello.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      BridgeHello()..mergeFromBuffer(data, registry);
  factory BridgeHello.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      BridgeHello()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'BridgeHello',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'linuxcnc_ws'),
      createEmptyInstance: BridgeHello.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'type')
    ..aOS(2, _omitFieldNames ? '' : 'server')
    ..aOS(3, _omitFieldNames ? '' : 'server_version')
    ..aOS(4, _omitFieldNames ? '' : 'linuxcnc_version')
    ..p<$core.int>(
        5, _omitFieldNames ? '' : 'protocol_versions', $pb.PbFieldType.K3)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  BridgeHello clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  BridgeHello copyWith(void Function(BridgeHello) updates) =>
      super.copyWith((message) => updates(message as BridgeHello))
          as BridgeHello;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use BridgeHello() / BridgeHello.new instead')
  static BridgeHello create() => BridgeHello._();
  static $pb.GeneratedMessage $_createMessage() => BridgeHello._();
  @$core.override
  BridgeHello createEmptyInstance() => BridgeHello._();
  @$core.pragma('dart2js:noInline')
  static BridgeHello getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<BridgeHello>(
          BridgeHello.$_createMessage);
  static BridgeHello? _defaultInstance;

  /// Always "hello".
  @$pb.TagNumber(1)
  $core.String get type => $_getSZ(0);
  @$pb.TagNumber(1)
  set type($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasType() => $_has(0);
  @$pb.TagNumber(1)
  void clearType() => $_clearField(1);

  /// Server identity; always "linuxcnc-ws" for this bridge.
  @$pb.TagNumber(2)
  $core.String get server => $_getSZ(1);
  @$pb.TagNumber(2)
  set server($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasServer() => $_has(1);
  @$pb.TagNumber(2)
  void clearServer() => $_clearField(2);

  /// Bridge daemon version.
  @$pb.TagNumber(3)
  $core.String get serverVersion => $_getSZ(2);
  @$pb.TagNumber(3)
  set serverVersion($core.String value) => $_setString(2, value);
  @$pb.TagNumber(3)
  $core.bool hasServerVersion() => $_has(2);
  @$pb.TagNumber(3)
  void clearServerVersion() => $_clearField(3);

  /// Version of the LinuxCNC installation the bridge is attached to.
  @$pb.TagNumber(4)
  $core.String get linuxcncVersion => $_getSZ(3);
  @$pb.TagNumber(4)
  set linuxcncVersion($core.String value) => $_setString(3, value);
  @$pb.TagNumber(4)
  $core.bool hasLinuxcncVersion() => $_has(3);
  @$pb.TagNumber(4)
  void clearLinuxcncVersion() => $_clearField(4);

  /// Protocol versions the bridge can speak.
  @$pb.TagNumber(5)
  $pb.PbList<$core.int> get protocolVersions => $_getList(4);
}

/// Acknowledges the client's protocol version selection.
class VersionSelected extends $pb.GeneratedMessage {
  factory VersionSelected({
    $core.String? type,
    $core.int? protocolVersion,
  }) {
    final result = VersionSelected._();
    if (type != null) result.type = type;
    if (protocolVersion != null) result.protocolVersion = protocolVersion;
    return result;
  }

  VersionSelected._();

  factory VersionSelected.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      VersionSelected()..mergeFromBuffer(data, registry);
  factory VersionSelected.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      VersionSelected()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'VersionSelected',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'linuxcnc_ws'),
      createEmptyInstance: VersionSelected.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'type')
    ..aI(2, _omitFieldNames ? '' : 'protocol_version')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  VersionSelected clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  VersionSelected copyWith(void Function(VersionSelected) updates) =>
      super.copyWith((message) => updates(message as VersionSelected))
          as VersionSelected;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use VersionSelected() / VersionSelected.new instead')
  static VersionSelected create() => VersionSelected._();
  static $pb.GeneratedMessage $_createMessage() => VersionSelected._();
  @$core.override
  VersionSelected createEmptyInstance() => VersionSelected._();
  @$core.pragma('dart2js:noInline')
  static VersionSelected getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<VersionSelected>(
          VersionSelected.$_createMessage);
  static VersionSelected? _defaultInstance;

  /// Always "version_selected".
  @$pb.TagNumber(1)
  $core.String get type => $_getSZ(0);
  @$pb.TagNumber(1)
  set type($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasType() => $_has(0);
  @$pb.TagNumber(1)
  void clearType() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.int get protocolVersion => $_getIZ(1);
  @$pb.TagNumber(2)
  set protocolVersion($core.int value) => $_setSignedInt32(1, value);
  @$pb.TagNumber(2)
  $core.bool hasProtocolVersion() => $_has(1);
  @$pb.TagNumber(2)
  void clearProtocolVersion() => $_clearField(2);
}

/// An error reply from the bridge.
class BridgeError extends $pb.GeneratedMessage {
  factory BridgeError({
    $core.String? type,
    $core.String? error,
    $core.String? detail,
    $core.Iterable<$core.int>? protocolVersions,
    $core.String? requestId,
  }) {
    final result = BridgeError._();
    if (type != null) result.type = type;
    if (error != null) result.error = error;
    if (detail != null) result.detail = detail;
    if (protocolVersions != null)
      result.protocolVersions.addAll(protocolVersions);
    if (requestId != null) result.requestId = requestId;
    return result;
  }

  BridgeError._();

  factory BridgeError.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      BridgeError()..mergeFromBuffer(data, registry);
  factory BridgeError.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      BridgeError()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'BridgeError',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'linuxcnc_ws'),
      createEmptyInstance: BridgeError.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'type')
    ..aOS(2, _omitFieldNames ? '' : 'error')
    ..aOS(3, _omitFieldNames ? '' : 'detail')
    ..p<$core.int>(
        4, _omitFieldNames ? '' : 'protocol_versions', $pb.PbFieldType.K3)
    ..aOS(5, _omitFieldNames ? '' : 'request_id')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  BridgeError clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  BridgeError copyWith(void Function(BridgeError) updates) =>
      super.copyWith((message) => updates(message as BridgeError))
          as BridgeError;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use BridgeError() / BridgeError.new instead')
  static BridgeError create() => BridgeError._();
  static $pb.GeneratedMessage $_createMessage() => BridgeError._();
  @$core.override
  BridgeError createEmptyInstance() => BridgeError._();
  @$core.pragma('dart2js:noInline')
  static BridgeError getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<BridgeError>(
          BridgeError.$_createMessage);
  static BridgeError? _defaultInstance;

  /// Always "error".
  @$pb.TagNumber(1)
  $core.String get type => $_getSZ(0);
  @$pb.TagNumber(1)
  set type($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasType() => $_has(0);
  @$pb.TagNumber(1)
  void clearType() => $_clearField(1);

  /// Machine-readable error code (e.g. "unsupported_protocol_version").
  @$pb.TagNumber(2)
  $core.String get error => $_getSZ(1);
  @$pb.TagNumber(2)
  set error($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasError() => $_has(1);
  @$pb.TagNumber(2)
  void clearError() => $_clearField(2);

  /// Human-readable detail, when available.
  @$pb.TagNumber(3)
  $core.String get detail => $_getSZ(2);
  @$pb.TagNumber(3)
  set detail($core.String value) => $_setString(2, value);
  @$pb.TagNumber(3)
  $core.bool hasDetail() => $_has(2);
  @$pb.TagNumber(3)
  void clearDetail() => $_clearField(3);

  /// Protocol versions the bridge can speak; populated on handshake
  /// failures, empty otherwise.
  @$pb.TagNumber(4)
  $pb.PbList<$core.int> get protocolVersions => $_getList(3);

  /// The `request_id` of the [ValidateRequest] or [CommandRequest] this
  /// error answers, so the client fails that request alone. Empty on an
  /// error that answers any other frame, and when the request carried
  /// none. A bridge that predates the field sends an error without it,
  /// which is how a client tells that bridge's errors from this one's.
  /// A command that answers at completion and fails there (error
  /// "command_failed") is answered with this error.
  @$pb.TagNumber(5)
  $core.String get requestId => $_getSZ(4);
  @$pb.TagNumber(5)
  set requestId($core.String value) => $_setString(4, value);
  @$pb.TagNumber(5)
  $core.bool hasRequestId() => $_has(4);
  @$pb.TagNumber(5)
  void clearRequestId() => $_clearField(5);
}

/// A full status snapshot: verbatim stat transcription plus messages
/// drained from the error channel.
class StatusSnapshot extends $pb.GeneratedMessage {
  factory StatusSnapshot({
    $core.String? type,
    LinuxCncStat? stat,
    $core.Iterable<LinuxCncErrorMessage>? errors,
    LinuxCncMachineDefinition? definition,
    ToolChangeRequest? toolChange,
    $core.Iterable<$core.MapEntry<$core.String, $core.String>>? sampledValues,
    $core.int? parameterEpoch,
  }) {
    final result = StatusSnapshot._();
    if (type != null) result.type = type;
    if (stat != null) result.stat = stat;
    if (errors != null) result.errors.addAll(errors);
    if (definition != null) result.definition = definition;
    if (toolChange != null) result.toolChange = toolChange;
    if (sampledValues != null) result.sampledValues.addEntries(sampledValues);
    if (parameterEpoch != null) result.parameterEpoch = parameterEpoch;
    return result;
  }

  StatusSnapshot._();

  factory StatusSnapshot.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      StatusSnapshot()..mergeFromBuffer(data, registry);
  factory StatusSnapshot.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      StatusSnapshot()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'StatusSnapshot',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'linuxcnc_ws'),
      createEmptyInstance: StatusSnapshot.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'type')
    ..aOM<LinuxCncStat>(2, _omitFieldNames ? '' : 'stat',
        subBuilder: LinuxCncStat.$_createMessage)
    ..pPM<LinuxCncErrorMessage>(3, _omitFieldNames ? '' : 'errors',
        subBuilder: LinuxCncErrorMessage.$_createMessage)
    ..aOM<LinuxCncMachineDefinition>(4, _omitFieldNames ? '' : 'definition',
        subBuilder: LinuxCncMachineDefinition.$_createMessage)
    ..aOM<ToolChangeRequest>(5, _omitFieldNames ? '' : 'tool_change',
        subBuilder: ToolChangeRequest.$_createMessage)
    ..m<$core.String, $core.String>(6, _omitFieldNames ? '' : 'sampled_values',
        entryClassName: 'StatusSnapshot.SampledValuesEntry',
        keyFieldType: $pb.PbFieldType.OS,
        valueFieldType: $pb.PbFieldType.OS,
        packageName: const $pb.PackageName('linuxcnc_ws'))
    ..aI(7, _omitFieldNames ? '' : 'parameter_epoch',
        fieldType: $pb.PbFieldType.OU3)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  StatusSnapshot clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  StatusSnapshot copyWith(void Function(StatusSnapshot) updates) =>
      super.copyWith((message) => updates(message as StatusSnapshot))
          as StatusSnapshot;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use StatusSnapshot() / StatusSnapshot.new instead')
  static StatusSnapshot create() => StatusSnapshot._();
  static $pb.GeneratedMessage $_createMessage() => StatusSnapshot._();
  @$core.override
  StatusSnapshot createEmptyInstance() => StatusSnapshot._();
  @$core.pragma('dart2js:noInline')
  static StatusSnapshot getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<StatusSnapshot>(
          StatusSnapshot.$_createMessage);
  static StatusSnapshot? _defaultInstance;

  /// Always "status".
  @$pb.TagNumber(1)
  $core.String get type => $_getSZ(0);
  @$pb.TagNumber(1)
  set type($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasType() => $_has(0);
  @$pb.TagNumber(1)
  void clearType() => $_clearField(1);

  @$pb.TagNumber(2)
  LinuxCncStat get stat => $_getN(1);
  @$pb.TagNumber(2)
  set stat(LinuxCncStat value) => $_setField(2, value);
  @$pb.TagNumber(2)
  $core.bool hasStat() => $_has(1);
  @$pb.TagNumber(2)
  void clearStat() => $_clearField(2);
  @$pb.TagNumber(2)
  LinuxCncStat ensureStat() => $_ensure(1);

  @$pb.TagNumber(3)
  $pb.PbList<LinuxCncErrorMessage> get errors => $_getList(2);

  /// Static machine definition, populated only on the first snapshot of
  /// each connection (and again only if it changes), omitted on every
  /// subsequent frame. Definition is read once per connection from the
  /// INI — it is not live state, so it is not streamed at liveness rate.
  /// A reconnecting client re-receives it on the new connection's first
  /// snapshot. It is a sibling of `stat`, never a
  /// field inside it: definition must not masquerade as live state.
  @$pb.TagNumber(4)
  LinuxCncMachineDefinition get definition => $_getN(3);
  @$pb.TagNumber(4)
  set definition(LinuxCncMachineDefinition value) => $_setField(4, value);
  @$pb.TagNumber(4)
  $core.bool hasDefinition() => $_has(3);
  @$pb.TagNumber(4)
  void clearDefinition() => $_clearField(4);
  @$pb.TagNumber(4)
  LinuxCncMachineDefinition ensureDefinition() => $_ensure(3);

  /// Pending manual tool change. Populated when the interpreter is stalled on an M6 manual tool change
  /// and the bridge owns the io handshake; omitted otherwise. A sibling of
  /// `stat`: it is bridge-derived handshake state read from HAL, not a
  /// native stat field. The operator confirms with the `tool_changed`
  /// command, which drives the acknowledgement.
  @$pb.TagNumber(5)
  ToolChangeRequest get toolChange => $_getN(4);
  @$pb.TagNumber(5)
  set toolChange(ToolChangeRequest value) => $_setField(5, value);
  @$pb.TagNumber(5)
  $core.bool hasToolChange() => $_has(4);
  @$pb.TagNumber(5)
  void clearToolChange() => $_clearField(5);
  @$pb.TagNumber(5)
  ToolChangeRequest ensureToolChange() => $_ensure(4);

  /// Display-rate samples of the operator's pinned HAL nodes: the value
  /// `hal.get_value(name)` returned this frame, keyed by the
  /// [StatusRequest.pinned_names] the client sent. Empty when none were
  /// requested or HAL is unavailable. A client refreshes pinned nodes from
  /// this at display rate and the rest of the HAL graph at the slow
  /// [HalIntrospectRequest] rate.
  @$pb.TagNumber(6)
  $pb.PbMap<$core.String, $core.String> get sampledValues => $_getMap(5);

  /// A count the bridge advances each time the controller may have changed
  /// its stored parameters (work offsets, G28, G30): a command reached task,
  /// the task state or mode changed, the interpreter or executor changed
  /// state, or the parameter file was written. The bridge's own parameter
  /// read ([ParametersRequest]) does not advance it. A client asks again
  /// with a [ParametersRequest] when the count differs from the last one it
  /// saw on the connection. The value itself carries no meaning, and it
  /// wraps at 2^32.
  @$pb.TagNumber(7)
  $core.int get parameterEpoch => $_getIZ(6);
  @$pb.TagNumber(7)
  set parameterEpoch($core.int value) => $_setUnsignedInt32(6, value);
  @$pb.TagNumber(7)
  $core.bool hasParameterEpoch() => $_has(6);
  @$pb.TagNumber(7)
  void clearParameterEpoch() => $_clearField(7);
}

/// A pending manual tool change the operator must acknowledge. Present on
/// a [StatusSnapshot] only while the interpreter waits for the io
/// handshake to complete.
class ToolChangeRequest extends $pb.GeneratedMessage {
  factory ToolChangeRequest({
    $core.bool? pending,
    $core.int? toolNumber,
  }) {
    final result = ToolChangeRequest._();
    if (pending != null) result.pending = pending;
    if (toolNumber != null) result.toolNumber = toolNumber;
    return result;
  }

  ToolChangeRequest._();

  factory ToolChangeRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ToolChangeRequest()..mergeFromBuffer(data, registry);
  factory ToolChangeRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ToolChangeRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'ToolChangeRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'linuxcnc_ws'),
      createEmptyInstance: ToolChangeRequest.$_createMessage)
    ..aOB(1, _omitFieldNames ? '' : 'pending')
    ..aI(2, _omitFieldNames ? '' : 'tool_number')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ToolChangeRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ToolChangeRequest copyWith(void Function(ToolChangeRequest) updates) =>
      super.copyWith((message) => updates(message as ToolChangeRequest))
          as ToolChangeRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use ToolChangeRequest() / ToolChangeRequest.new instead')
  static ToolChangeRequest create() => ToolChangeRequest._();
  static $pb.GeneratedMessage $_createMessage() => ToolChangeRequest._();
  @$core.override
  ToolChangeRequest createEmptyInstance() => ToolChangeRequest._();
  @$core.pragma('dart2js:noInline')
  static ToolChangeRequest getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<ToolChangeRequest>(
          ToolChangeRequest.$_createMessage);
  static ToolChangeRequest? _defaultInstance;

  /// Always true when present — the message's presence is the pending
  /// signal, and the field documents it explicitly on the wire.
  @$pb.TagNumber(1)
  $core.bool get pending => $_getBF(0);
  @$pb.TagNumber(1)
  set pending($core.bool value) => $_setBool(0, value);
  @$pb.TagNumber(1)
  $core.bool hasPending() => $_has(0);
  @$pb.TagNumber(1)
  void clearPending() => $_clearField(1);

  /// The requested tool number (the M6's T-word, via
  /// `iocontrol.0.tool-prep-number`). 0 when the controller reports none.
  @$pb.TagNumber(2)
  $core.int get toolNumber => $_getIZ(1);
  @$pb.TagNumber(2)
  set toolNumber($core.int value) => $_setSignedInt32(1, value);
  @$pb.TagNumber(2)
  $core.bool hasToolNumber() => $_has(1);
  @$pb.TagNumber(2)
  void clearToolNumber() => $_clearField(2);
}

/// Acknowledges a dispatched command. Dispatch is non-blocking: serial
/// is the NML serial of the queued command, and completion is observed
/// when a later snapshot's echo_serial_number reaches it.
///
/// A `home` that carries a `request_id` is acknowledged twice: once on
/// dispatch, and again with `completed` set once the command has
/// finished and no joint is homing. The second ack follows the status
/// snapshot that first shows the cycle ended, on the same connection. A
/// home the controller refuses is answered with a [BridgeError] carrying
/// the `request_id` instead.
class CommandAck extends $pb.GeneratedMessage {
  factory CommandAck({
    $core.String? type,
    $core.String? command,
    $core.int? serial,
    $core.String? requestId,
    $core.bool? completed,
  }) {
    final result = CommandAck._();
    if (type != null) result.type = type;
    if (command != null) result.command = command;
    if (serial != null) result.serial = serial;
    if (requestId != null) result.requestId = requestId;
    if (completed != null) result.completed = completed;
    return result;
  }

  CommandAck._();

  factory CommandAck.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      CommandAck()..mergeFromBuffer(data, registry);
  factory CommandAck.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      CommandAck()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'CommandAck',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'linuxcnc_ws'),
      createEmptyInstance: CommandAck.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'type')
    ..aOS(2, _omitFieldNames ? '' : 'command')
    ..aI(3, _omitFieldNames ? '' : 'serial')
    ..aOS(4, _omitFieldNames ? '' : 'request_id')
    ..aOB(5, _omitFieldNames ? '' : 'completed')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  CommandAck clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  CommandAck copyWith(void Function(CommandAck) updates) =>
      super.copyWith((message) => updates(message as CommandAck)) as CommandAck;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use CommandAck() / CommandAck.new instead')
  static CommandAck create() => CommandAck._();
  static $pb.GeneratedMessage $_createMessage() => CommandAck._();
  @$core.override
  CommandAck createEmptyInstance() => CommandAck._();
  @$core.pragma('dart2js:noInline')
  static CommandAck getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<CommandAck>(CommandAck.$_createMessage);
  static CommandAck? _defaultInstance;

  /// Always "command_ack".
  @$pb.TagNumber(1)
  $core.String get type => $_getSZ(0);
  @$pb.TagNumber(1)
  set type($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasType() => $_has(0);
  @$pb.TagNumber(1)
  void clearType() => $_clearField(1);

  /// Echoes the dispatched command name.
  @$pb.TagNumber(2)
  $core.String get command => $_getSZ(1);
  @$pb.TagNumber(2)
  set command($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasCommand() => $_has(1);
  @$pb.TagNumber(2)
  void clearCommand() => $_clearField(2);

  @$pb.TagNumber(3)
  $core.int get serial => $_getIZ(2);
  @$pb.TagNumber(3)
  set serial($core.int value) => $_setSignedInt32(2, value);
  @$pb.TagNumber(3)
  $core.bool hasSerial() => $_has(2);
  @$pb.TagNumber(3)
  void clearSerial() => $_clearField(3);

  /// Echoes the request's `request_id`; empty when it carried none.
  @$pb.TagNumber(4)
  $core.String get requestId => $_getSZ(3);
  @$pb.TagNumber(4)
  set requestId($core.String value) => $_setString(3, value);
  @$pb.TagNumber(4)
  $core.bool hasRequestId() => $_has(3);
  @$pb.TagNumber(4)
  void clearRequestId() => $_clearField(4);

  /// Whether this ack reports the command finished rather than
  /// dispatched.
  @$pb.TagNumber(5)
  $core.bool get completed => $_getBF(4);
  @$pb.TagNumber(5)
  set completed($core.bool value) => $_setBool(4, value);
  @$pb.TagNumber(5)
  $core.bool hasCompleted() => $_has(4);
  @$pb.TagNumber(5)
  void clearCompleted() => $_clearField(5);
}

/// Result of a program-file upload. Returned as the ProtoJSON body of the HTTP `PUT /files/{name}` data-plane response —
/// the bulk file bytes travel over HTTP, not this WebSocket control
/// channel, but the structured result stays on the schema.
class FileUploadResult extends $pb.GeneratedMessage {
  factory FileUploadResult({
    $core.String? type,
    $core.String? path,
    $core.String? sha256,
    $fixnum.Int64? size,
  }) {
    final result = FileUploadResult._();
    if (type != null) result.type = type;
    if (path != null) result.path = path;
    if (sha256 != null) result.sha256 = sha256;
    if (size != null) result.size = size;
    return result;
  }

  FileUploadResult._();

  factory FileUploadResult.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      FileUploadResult()..mergeFromBuffer(data, registry);
  factory FileUploadResult.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      FileUploadResult()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'FileUploadResult',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'linuxcnc_ws'),
      createEmptyInstance: FileUploadResult.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'type')
    ..aOS(2, _omitFieldNames ? '' : 'path')
    ..aOS(3, _omitFieldNames ? '' : 'sha256')
    ..aInt64(4, _omitFieldNames ? '' : 'size')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  FileUploadResult clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  FileUploadResult copyWith(void Function(FileUploadResult) updates) =>
      super.copyWith((message) => updates(message as FileUploadResult))
          as FileUploadResult;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use FileUploadResult() / FileUploadResult.new instead')
  static FileUploadResult create() => FileUploadResult._();
  static $pb.GeneratedMessage $_createMessage() => FileUploadResult._();
  @$core.override
  FileUploadResult createEmptyInstance() => FileUploadResult._();
  @$core.pragma('dart2js:noInline')
  static FileUploadResult getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<FileUploadResult>(
          FileUploadResult.$_createMessage);
  static FileUploadResult? _defaultInstance;

  /// Always "file_upload_result".
  @$pb.TagNumber(1)
  $core.String get type => $_getSZ(0);
  @$pb.TagNumber(1)
  set type($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasType() => $_has(0);
  @$pb.TagNumber(1)
  void clearType() => $_clearField(1);

  /// Controller-absolute path of the stored file; the value to pass to
  /// a subsequent program-open command.
  @$pb.TagNumber(2)
  $core.String get path => $_getSZ(1);
  @$pb.TagNumber(2)
  set path($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasPath() => $_has(1);
  @$pb.TagNumber(2)
  void clearPath() => $_clearField(2);

  /// Lowercase hex SHA-256 of the stored bytes — the sender checks it
  /// against its local copy to confirm the upload arrived intact.
  @$pb.TagNumber(3)
  $core.String get sha256 => $_getSZ(2);
  @$pb.TagNumber(3)
  set sha256($core.String value) => $_setString(2, value);
  @$pb.TagNumber(3)
  $core.bool hasSha256() => $_has(2);
  @$pb.TagNumber(3)
  void clearSha256() => $_clearField(3);

  /// Stored byte count.
  @$pb.TagNumber(4)
  $fixnum.Int64 get size => $_getI64(3);
  @$pb.TagNumber(4)
  set size($fixnum.Int64 value) => $_setInt64(3, value);
  @$pb.TagNumber(4)
  $core.bool hasSize() => $_has(3);
  @$pb.TagNumber(4)
  void clearSize() => $_clearField(4);
}

/// A directory listing of the controller's program library, returned as
/// the ProtoJSON body of the HTTP `GET /files` data-plane response.
///
/// The library is a tree, not a flat list — both `nc_files` and CAM
/// output folders nest. The listing carries
/// it as a flat sequence of file entries, each tagged with its path
/// relative to the program directory root; the client groups entries by
/// path segment to reconstruct the tree. This shape is faithful (a file
/// is a file regardless of depth) and keeps the wire form simple.
///
/// The root is the controller's `[DISPLAY] PROGRAM_PREFIX` (the same
/// directory the upload data-plane writes into); everything beneath it,
/// including the subdirectories clients upload into, is enumerated —
/// operators may have placed files anywhere.
class FileListing extends $pb.GeneratedMessage {
  factory FileListing({
    $core.String? type,
    $core.Iterable<FileEntry>? entries,
    $core.String? root,
  }) {
    final result = FileListing._();
    if (type != null) result.type = type;
    if (entries != null) result.entries.addAll(entries);
    if (root != null) result.root = root;
    return result;
  }

  FileListing._();

  factory FileListing.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      FileListing()..mergeFromBuffer(data, registry);
  factory FileListing.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      FileListing()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'FileListing',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'linuxcnc_ws'),
      createEmptyInstance: FileListing.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'type')
    ..pPM<FileEntry>(2, _omitFieldNames ? '' : 'entries',
        subBuilder: FileEntry.$_createMessage)
    ..aOS(3, _omitFieldNames ? '' : 'root')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  FileListing clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  FileListing copyWith(void Function(FileListing) updates) =>
      super.copyWith((message) => updates(message as FileListing))
          as FileListing;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use FileListing() / FileListing.new instead')
  static FileListing create() => FileListing._();
  static $pb.GeneratedMessage $_createMessage() => FileListing._();
  @$core.override
  FileListing createEmptyInstance() => FileListing._();
  @$core.pragma('dart2js:noInline')
  static FileListing getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<FileListing>(
          FileListing.$_createMessage);
  static FileListing? _defaultInstance;

  /// Always "file_listing".
  @$pb.TagNumber(1)
  $core.String get type => $_getSZ(0);
  @$pb.TagNumber(1)
  set type($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasType() => $_has(0);
  @$pb.TagNumber(1)
  void clearType() => $_clearField(1);

  /// One entry per regular file found under the program directory.
  /// Empty when the directory holds no files.
  @$pb.TagNumber(2)
  $pb.PbList<FileEntry> get entries => $_getList(1);

  /// The program directory root — the controller's `[DISPLAY]
  /// PROGRAM_PREFIX`. A client can label the library with its basename
  /// (e.g. "nc_files"), the way an editor names the open folder.
  @$pb.TagNumber(3)
  $core.String get root => $_getSZ(2);
  @$pb.TagNumber(3)
  set root($core.String value) => $_setString(2, value);
  @$pb.TagNumber(3)
  $core.bool hasRoot() => $_has(2);
  @$pb.TagNumber(3)
  void clearRoot() => $_clearField(3);
}

/// One file in a [FileListing].
class FileEntry extends $pb.GeneratedMessage {
  factory FileEntry({
    $core.String? path,
    $fixnum.Int64? size,
    $core.bool? isDirectory,
  }) {
    final result = FileEntry._();
    if (path != null) result.path = path;
    if (size != null) result.size = size;
    if (isDirectory != null) result.isDirectory = isDirectory;
    return result;
  }

  FileEntry._();

  factory FileEntry.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      FileEntry()..mergeFromBuffer(data, registry);
  factory FileEntry.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      FileEntry()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'FileEntry',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'linuxcnc_ws'),
      createEmptyInstance: FileEntry.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'path')
    ..aInt64(2, _omitFieldNames ? '' : 'size')
    ..aOB(3, _omitFieldNames ? '' : 'is_directory')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  FileEntry clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  FileEntry copyWith(void Function(FileEntry) updates) =>
      super.copyWith((message) => updates(message as FileEntry)) as FileEntry;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use FileEntry() / FileEntry.new instead')
  static FileEntry create() => FileEntry._();
  static $pb.GeneratedMessage $_createMessage() => FileEntry._();
  @$core.override
  FileEntry createEmptyInstance() => FileEntry._();
  @$core.pragma('dart2js:noInline')
  static FileEntry getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<FileEntry>(FileEntry.$_createMessage);
  static FileEntry? _defaultInstance;

  /// Path relative to the program directory root, with `/` separators
  /// (e.g. "part.ngc" or "cam/out/part.ngc"). The same value the
  /// client passes to the `GET /files/{path}` fetch data-plane.
  @$pb.TagNumber(1)
  $core.String get path => $_getSZ(0);
  @$pb.TagNumber(1)
  set path($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasPath() => $_has(0);
  @$pb.TagNumber(1)
  void clearPath() => $_clearField(1);

  /// File size in bytes.
  @$pb.TagNumber(2)
  $fixnum.Int64 get size => $_getI64(1);
  @$pb.TagNumber(2)
  set size($fixnum.Int64 value) => $_setInt64(1, value);
  @$pb.TagNumber(2)
  $core.bool hasSize() => $_has(1);
  @$pb.TagNumber(2)
  void clearSize() => $_clearField(2);

  /// True when the entry is a directory rather than a regular file.
  /// Omitted (false) for files. Present so a client can surface empty
  /// directories the file-only walk would otherwise drop.
  @$pb.TagNumber(3)
  $core.bool get isDirectory => $_getBF(2);
  @$pb.TagNumber(3)
  set isDirectory($core.bool value) => $_setBool(2, value);
  @$pb.TagNumber(3)
  $core.bool hasIsDirectory() => $_has(2);
  @$pb.TagNumber(3)
  void clearIsDirectory() => $_clearField(3);
}

/// Result of validating a program through the controller's own RS274
/// interpreter. Returned in reply to a [ValidateRequest] over the
/// WebSocket control plane.
///
/// A client parsing G-code with its own parser cannot see controller
/// semantics (the tool table, tool-length offsets, O-word
/// subroutines, remaps, expressions). The bridge runs the selected file
/// through standalone `rs274` against the live tool table and parameter
/// file — the same interpreter the controller executes with — so a fault
/// the controller's interpreter would raise surfaces at load instead of
/// ~1000 lines into the run.
class ValidationResult extends $pb.GeneratedMessage {
  factory ValidationResult({
    $core.String? type,
    $core.bool? ok,
    $core.String? errorText,
    $core.String? lineText,
    $core.int? lineNumber,
    $core.String? requestId,
    $core.String? sha256,
  }) {
    final result = ValidationResult._();
    if (type != null) result.type = type;
    if (ok != null) result.ok = ok;
    if (errorText != null) result.errorText = errorText;
    if (lineText != null) result.lineText = lineText;
    if (lineNumber != null) result.lineNumber = lineNumber;
    if (requestId != null) result.requestId = requestId;
    if (sha256 != null) result.sha256 = sha256;
    return result;
  }

  ValidationResult._();

  factory ValidationResult.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ValidationResult()..mergeFromBuffer(data, registry);
  factory ValidationResult.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ValidationResult()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'ValidationResult',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'linuxcnc_ws'),
      createEmptyInstance: ValidationResult.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'type')
    ..aOB(2, _omitFieldNames ? '' : 'ok')
    ..aOS(3, _omitFieldNames ? '' : 'error_text')
    ..aOS(4, _omitFieldNames ? '' : 'line_text')
    ..aI(5, _omitFieldNames ? '' : 'line_number')
    ..aOS(6, _omitFieldNames ? '' : 'request_id')
    ..aOS(7, _omitFieldNames ? '' : 'sha256')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ValidationResult clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ValidationResult copyWith(void Function(ValidationResult) updates) =>
      super.copyWith((message) => updates(message as ValidationResult))
          as ValidationResult;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use ValidationResult() / ValidationResult.new instead')
  static ValidationResult create() => ValidationResult._();
  static $pb.GeneratedMessage $_createMessage() => ValidationResult._();
  @$core.override
  ValidationResult createEmptyInstance() => ValidationResult._();
  @$core.pragma('dart2js:noInline')
  static ValidationResult getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<ValidationResult>(
          ValidationResult.$_createMessage);
  static ValidationResult? _defaultInstance;

  /// Always "validation_result".
  @$pb.TagNumber(1)
  $core.String get type => $_getSZ(0);
  @$pb.TagNumber(1)
  set type($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasType() => $_has(0);
  @$pb.TagNumber(1)
  void clearType() => $_clearField(1);

  /// True when the interpreter accepted the whole program (rs274 exited
  /// cleanly); false when it faulted.
  @$pb.TagNumber(2)
  $core.bool get ok => $_getBF(1);
  @$pb.TagNumber(2)
  set ok($core.bool value) => $_setBool(1, value);
  @$pb.TagNumber(2)
  $core.bool hasOk() => $_has(1);
  @$pb.TagNumber(2)
  void clearOk() => $_clearField(2);

  /// The interpreter's error message, e.g. "Tool 5 not in tool table".
  /// Empty when `ok`.
  @$pb.TagNumber(3)
  $core.String get errorText => $_getSZ(2);
  @$pb.TagNumber(3)
  set errorText($core.String value) => $_setString(2, value);
  @$pb.TagNumber(3)
  $core.bool hasErrorText() => $_has(2);
  @$pb.TagNumber(3)
  void clearErrorText() => $_clearField(3);

  /// The source G-code line the interpreter faulted on — the offending
  /// line's text, the interpreter's own error location citation. Empty
  /// when `ok` or when the interpreter reported no line.
  @$pb.TagNumber(4)
  $core.String get lineText => $_getSZ(3);
  @$pb.TagNumber(4)
  set lineText($core.String value) => $_setString(3, value);
  @$pb.TagNumber(4)
  $core.bool hasLineText() => $_has(3);
  @$pb.TagNumber(4)
  void clearLineText() => $_clearField(4);

  /// 1-based number of the faulting line within the program, or 0 when
  /// `ok` or unknown. The interpreter read frontier is ahead of motion;
  /// this is where interpretation stopped, the error location.
  @$pb.TagNumber(5)
  $core.int get lineNumber => $_getIZ(4);
  @$pb.TagNumber(5)
  set lineNumber($core.int value) => $_setSignedInt32(4, value);
  @$pb.TagNumber(5)
  $core.bool hasLineNumber() => $_has(4);
  @$pb.TagNumber(5)
  void clearLineNumber() => $_clearField(5);

  /// The `request_id` of the [ValidateRequest] this result answers. The
  /// client takes a result only when it matches the request it is waiting
  /// on, because a result that arrives after its request was given up
  /// would otherwise read as the verdict on the next program. Empty when
  /// the request carried none.
  @$pb.TagNumber(6)
  $core.String get requestId => $_getSZ(5);
  @$pb.TagNumber(6)
  set requestId($core.String value) => $_setString(5, value);
  @$pb.TagNumber(6)
  $core.bool hasRequestId() => $_has(5);
  @$pb.TagNumber(6)
  void clearRequestId() => $_clearField(6);

  /// Lowercase-hex SHA-256 of the program bytes the interpreter was given,
  /// the checksum the `GET /files/{path}` fetch reports. The client
  /// compares it with the checksum of the program it holds, so a verdict
  /// on a file changed since the fetch is not read as a verdict on the
  /// fetched program.
  @$pb.TagNumber(7)
  $core.String get sha256 => $_getSZ(6);
  @$pb.TagNumber(7)
  set sha256($core.String value) => $_setString(6, value);
  @$pb.TagNumber(7)
  $core.bool hasSha256() => $_has(6);
  @$pb.TagNumber(7)
  void clearSha256() => $_clearField(7);
}

/// Live HAL introspection: the whole pin/signal/param graph in one bulk
/// enumeration. Returned in reply to a [HalIntrospectRequest] over the
/// WebSocket control plane, off the display-rate status stream — the
/// client polls it at a slow rate and only while it displays the graph.
///
/// The bridge reads HAL via the `linuxcnc`-provided `hal` binding's bulk
/// enumeration (`get_info_pins`/`get_info_signals`/`get_info_params`) and
/// transcribes verbatim; type/direction decoding and the dotted-name tree
/// are the client's job.
class HalIntrospectReply extends $pb.GeneratedMessage {
  factory HalIntrospectReply({
    $core.String? type,
    $core.Iterable<HalNode>? nodes,
  }) {
    final result = HalIntrospectReply._();
    if (type != null) result.type = type;
    if (nodes != null) result.nodes.addAll(nodes);
    return result;
  }

  HalIntrospectReply._();

  factory HalIntrospectReply.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      HalIntrospectReply()..mergeFromBuffer(data, registry);
  factory HalIntrospectReply.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      HalIntrospectReply()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'HalIntrospectReply',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'linuxcnc_ws'),
      createEmptyInstance: HalIntrospectReply.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'type')
    ..pPM<HalNode>(2, _omitFieldNames ? '' : 'nodes',
        subBuilder: HalNode.$_createMessage)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  HalIntrospectReply clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  HalIntrospectReply copyWith(void Function(HalIntrospectReply) updates) =>
      super.copyWith((message) => updates(message as HalIntrospectReply))
          as HalIntrospectReply;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use HalIntrospectReply() / HalIntrospectReply.new instead')
  static HalIntrospectReply create() => HalIntrospectReply._();
  static $pb.GeneratedMessage $_createMessage() => HalIntrospectReply._();
  @$core.override
  HalIntrospectReply createEmptyInstance() => HalIntrospectReply._();
  @$core.pragma('dart2js:noInline')
  static HalIntrospectReply getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<HalIntrospectReply>(
          HalIntrospectReply.$_createMessage);
  static HalIntrospectReply? _defaultInstance;

  /// Always "hal_introspect".
  @$pb.TagNumber(1)
  $core.String get type => $_getSZ(0);
  @$pb.TagNumber(1)
  set type($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasType() => $_has(0);
  @$pb.TagNumber(1)
  void clearType() => $_clearField(1);

  /// Every HAL entry, flat. The client splits each `name` on `.` to build
  /// the tree. Empty when HAL is unavailable (the bridge serves on, the
  /// section renders empty).
  @$pb.TagNumber(2)
  $pb.PbList<HalNode> get nodes => $_getList(1);
}

/// One HAL pin, signal, or parameter. The `type` and `direction` integers
/// are HAL's own enum values, transcribed untranslated (hal.h
/// `hal_type_t`, `hal_pin_dir_t`/`hal_param_dir_t`); the client decodes
/// them. `direction` is absent for signals (HAL
/// signals carry no direction, only a driver), so it is optional.
class HalNode extends $pb.GeneratedMessage {
  factory HalNode({
    $core.String? name,
    $core.int? type,
    $core.int? direction,
    $core.String? value,
    $core.String? kind,
  }) {
    final result = HalNode._();
    if (name != null) result.name = name;
    if (type != null) result.type = type;
    if (direction != null) result.direction = direction;
    if (value != null) result.value = value;
    if (kind != null) result.kind = kind;
    return result;
  }

  HalNode._();

  factory HalNode.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      HalNode()..mergeFromBuffer(data, registry);
  factory HalNode.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      HalNode()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'HalNode',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'linuxcnc_ws'),
      createEmptyInstance: HalNode.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'name')
    ..aI(2, _omitFieldNames ? '' : 'type')
    ..aI(3, _omitFieldNames ? '' : 'direction')
    ..aOS(4, _omitFieldNames ? '' : 'value')
    ..aOS(5, _omitFieldNames ? '' : 'kind')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  HalNode clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  HalNode copyWith(void Function(HalNode) updates) =>
      super.copyWith((message) => updates(message as HalNode)) as HalNode;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use HalNode() / HalNode.new instead')
  static HalNode create() => HalNode._();
  static $pb.GeneratedMessage $_createMessage() => HalNode._();
  @$core.override
  HalNode createEmptyInstance() => HalNode._();
  @$core.pragma('dart2js:noInline')
  static HalNode getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<HalNode>(HalNode.$_createMessage);
  static HalNode? _defaultInstance;

  /// Dotted HAL name, verbatim (`joint.0.pos-fb`, `iocontrol.0.tool-prep-number`).
  @$pb.TagNumber(1)
  $core.String get name => $_getSZ(0);
  @$pb.TagNumber(1)
  set name($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasName() => $_has(0);
  @$pb.TagNumber(1)
  void clearName() => $_clearField(1);

  /// HAL type enum (hal.h `hal_type_t`: 1=bit, 2=float, 3=s32, 4=u32,
  /// 5=port, 6=s64, 7=u64). 0 when the binding does not report one
  /// (parameters omit TYPE).
  @$pb.TagNumber(2)
  $core.int get type => $_getIZ(1);
  @$pb.TagNumber(2)
  set type($core.int value) => $_setSignedInt32(1, value);
  @$pb.TagNumber(2)
  $core.bool hasType() => $_has(1);
  @$pb.TagNumber(2)
  void clearType() => $_clearField(2);

  /// HAL direction enum (hal.h: pin 16=in/32=out/48=io; param 64=ro/192=rw).
  /// Omitted for signals, which carry a driver rather than a direction.
  @$pb.TagNumber(3)
  $core.int get direction => $_getIZ(2);
  @$pb.TagNumber(3)
  set direction($core.int value) => $_setSignedInt32(2, value);
  @$pb.TagNumber(3)
  $core.bool hasDirection() => $_has(2);
  @$pb.TagNumber(3)
  void clearDirection() => $_clearField(3);

  /// Current value as a string, verbatim from the binding's `VALUE`
  /// (bool/int/float printed). Always present — every enumerated entry has
  /// a live value on LinuxCNC.
  @$pb.TagNumber(4)
  $core.String get value => $_getSZ(3);
  @$pb.TagNumber(4)
  set value($core.String value) => $_setString(3, value);
  @$pb.TagNumber(4)
  $core.bool hasValue() => $_has(3);
  @$pb.TagNumber(4)
  void clearValue() => $_clearField(4);

  /// Which of HAL's three object kinds this node is: "pin" (a component
  /// terminal), "signal" (the wire linking pins), or "param" (a component
  /// knob, not wired). Carried explicitly because the bridge enumerates the
  /// three via separate getters (`get_info_pins`/`get_info_signals`/
  /// `get_info_params`), so the kind is known at the source; the client
  /// must not re-infer it from which fields are present.
  @$pb.TagNumber(5)
  $core.String get kind => $_getSZ(4);
  @$pb.TagNumber(5)
  set kind($core.String value) => $_setString(4, value);
  @$pb.TagNumber(5)
  $core.bool hasKind() => $_has(4);
  @$pb.TagNumber(5)
  void clearKind() => $_clearField(5);
}

/// The interpreter's stored parameters, in reply to a [ParametersRequest]:
/// every work coordinate system's offset and the stored G28 and G30
/// positions. The status channel carries the active system's offset alone
/// (`g5x_offset`), so the bridge reads these from the interpreter's
/// parameter file (`[RS274NGC] PARAMETER_FILE`), numbered parameters
/// 5161-5169 (G28), 5181-5189 (G30) and 5221-5390 (G54 to G59.3).
///
/// The interpreter writes that file when it synchronises, not when a G10
/// or G30.1 runs. When the interpreter is idle the bridge first asks task
/// to synchronise (`linuxcnc.command.task_plan_synch`), so the values are
/// those the interpreter holds. While it reads or waits the bridge reads
/// the file as last written, and the [StatusSnapshot.parameter_epoch]
/// that follows prompts the next read.
///
/// Lists are empty when the file could not be read. Lengths and angles are
/// in the machine's units, as the stat's are.
class ParametersReply extends $pb.GeneratedMessage {
  factory ParametersReply({
    $core.String? type,
    $core.Iterable<WorkOffsetParameters>? workOffsets,
    $core.Iterable<$core.double>? g28,
    $core.Iterable<$core.double>? g30,
    $core.double? linearUnits,
  }) {
    final result = ParametersReply._();
    if (type != null) result.type = type;
    if (workOffsets != null) result.workOffsets.addAll(workOffsets);
    if (g28 != null) result.g28.addAll(g28);
    if (g30 != null) result.g30.addAll(g30);
    if (linearUnits != null) result.linearUnits = linearUnits;
    return result;
  }

  ParametersReply._();

  factory ParametersReply.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ParametersReply()..mergeFromBuffer(data, registry);
  factory ParametersReply.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ParametersReply()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'ParametersReply',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'linuxcnc_ws'),
      createEmptyInstance: ParametersReply.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'type')
    ..pPM<WorkOffsetParameters>(2, _omitFieldNames ? '' : 'work_offsets',
        subBuilder: WorkOffsetParameters.$_createMessage)
    ..p<$core.double>(3, _omitFieldNames ? '' : 'g28', $pb.PbFieldType.KD)
    ..p<$core.double>(4, _omitFieldNames ? '' : 'g30', $pb.PbFieldType.KD)
    ..aD(5, _omitFieldNames ? '' : 'linear_units')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ParametersReply clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ParametersReply copyWith(void Function(ParametersReply) updates) =>
      super.copyWith((message) => updates(message as ParametersReply))
          as ParametersReply;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use ParametersReply() / ParametersReply.new instead')
  static ParametersReply create() => ParametersReply._();
  static $pb.GeneratedMessage $_createMessage() => ParametersReply._();
  @$core.override
  ParametersReply createEmptyInstance() => ParametersReply._();
  @$core.pragma('dart2js:noInline')
  static ParametersReply getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<ParametersReply>(
          ParametersReply.$_createMessage);
  static ParametersReply? _defaultInstance;

  /// Always "parameters".
  @$pb.TagNumber(1)
  $core.String get type => $_getSZ(0);
  @$pb.TagNumber(1)
  set type($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasType() => $_has(0);
  @$pb.TagNumber(1)
  void clearType() => $_clearField(1);

  /// G54 to G59.3, in that order, each from its ten parameters.
  @$pb.TagNumber(2)
  $pb.PbList<WorkOffsetParameters> get workOffsets => $_getList(1);

  /// The stored G28 position, X Y Z A B C U V W, in machine coordinates
  /// (parameters 5161-5169).
  @$pb.TagNumber(3)
  $pb.PbList<$core.double> get g28 => $_getList(2);

  /// The stored G30 position, X Y Z A B C U V W, in machine coordinates
  /// (parameters 5181-5189).
  @$pb.TagNumber(4)
  $pb.PbList<$core.double> get g30 => $_getList(3);

  /// `stat.linear_units` when the bridge read the file: machine units per
  /// millimetre.
  @$pb.TagNumber(5)
  $core.double get linearUnits => $_getN(4);
  @$pb.TagNumber(5)
  set linearUnits($core.double value) => $_setDouble(4, value);
  @$pb.TagNumber(5)
  $core.bool hasLinearUnits() => $_has(4);
  @$pb.TagNumber(5)
  void clearLinearUnits() => $_clearField(5);
}

/// One work coordinate system's stored offset (for G54, parameters
/// 5221-5230; each later system 20 parameters on).
class WorkOffsetParameters extends $pb.GeneratedMessage {
  factory WorkOffsetParameters({
    $core.Iterable<$core.double>? offset,
    $core.double? rotation,
  }) {
    final result = WorkOffsetParameters._();
    if (offset != null) result.offset.addAll(offset);
    if (rotation != null) result.rotation = rotation;
    return result;
  }

  WorkOffsetParameters._();

  factory WorkOffsetParameters.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      WorkOffsetParameters()..mergeFromBuffer(data, registry);
  factory WorkOffsetParameters.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      WorkOffsetParameters()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'WorkOffsetParameters',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'linuxcnc_ws'),
      createEmptyInstance: WorkOffsetParameters.$_createMessage)
    ..p<$core.double>(1, _omitFieldNames ? '' : 'offset', $pb.PbFieldType.KD)
    ..aD(2, _omitFieldNames ? '' : 'rotation')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  WorkOffsetParameters clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  WorkOffsetParameters copyWith(void Function(WorkOffsetParameters) updates) =>
      super.copyWith((message) => updates(message as WorkOffsetParameters))
          as WorkOffsetParameters;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use WorkOffsetParameters() / WorkOffsetParameters.new instead')
  static WorkOffsetParameters create() => WorkOffsetParameters._();
  static $pb.GeneratedMessage $_createMessage() => WorkOffsetParameters._();
  @$core.override
  WorkOffsetParameters createEmptyInstance() => WorkOffsetParameters._();
  @$core.pragma('dart2js:noInline')
  static WorkOffsetParameters getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<WorkOffsetParameters>(
          WorkOffsetParameters.$_createMessage);
  static WorkOffsetParameters? _defaultInstance;

  /// X Y Z A B C U V W.
  @$pb.TagNumber(1)
  $pb.PbList<$core.double> get offset => $_getList(0);

  /// The XY rotation about Z (G10 L2 R), degrees.
  @$pb.TagNumber(2)
  $core.double get rotation => $_getN(1);
  @$pb.TagNumber(2)
  set rotation($core.double value) => $_setDouble(1, value);
  @$pb.TagNumber(2)
  $core.bool hasRotation() => $_has(1);
  @$pb.TagNumber(2)
  void clearRotation() => $_clearField(2);
}

/// Selects the protocol version; must be the first client message.
class SelectVersion extends $pb.GeneratedMessage {
  factory SelectVersion({
    $core.String? type,
    $core.int? protocolVersion,
  }) {
    final result = SelectVersion._();
    if (type != null) result.type = type;
    if (protocolVersion != null) result.protocolVersion = protocolVersion;
    return result;
  }

  SelectVersion._();

  factory SelectVersion.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SelectVersion()..mergeFromBuffer(data, registry);
  factory SelectVersion.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      SelectVersion()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'SelectVersion',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'linuxcnc_ws'),
      createEmptyInstance: SelectVersion.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'type')
    ..aI(2, _omitFieldNames ? '' : 'protocol_version')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SelectVersion clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  SelectVersion copyWith(void Function(SelectVersion) updates) =>
      super.copyWith((message) => updates(message as SelectVersion))
          as SelectVersion;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use SelectVersion() / SelectVersion.new instead')
  static SelectVersion create() => SelectVersion._();
  static $pb.GeneratedMessage $_createMessage() => SelectVersion._();
  @$core.override
  SelectVersion createEmptyInstance() => SelectVersion._();
  @$core.pragma('dart2js:noInline')
  static SelectVersion getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<SelectVersion>(
          SelectVersion.$_createMessage);
  static SelectVersion? _defaultInstance;

  /// Always "select_version".
  @$pb.TagNumber(1)
  $core.String get type => $_getSZ(0);
  @$pb.TagNumber(1)
  set type($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasType() => $_has(0);
  @$pb.TagNumber(1)
  void clearType() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.int get protocolVersion => $_getIZ(1);
  @$pb.TagNumber(2)
  set protocolVersion($core.int value) => $_setSignedInt32(1, value);
  @$pb.TagNumber(2)
  $core.bool hasProtocolVersion() => $_has(1);
  @$pb.TagNumber(2)
  void clearProtocolVersion() => $_clearField(2);
}

/// Requests one full status snapshot (client-paced polling).
class StatusRequest extends $pb.GeneratedMessage {
  factory StatusRequest({
    $core.String? type,
    $core.Iterable<$core.String>? pinnedNames,
  }) {
    final result = StatusRequest._();
    if (type != null) result.type = type;
    if (pinnedNames != null) result.pinnedNames.addAll(pinnedNames);
    return result;
  }

  StatusRequest._();

  factory StatusRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      StatusRequest()..mergeFromBuffer(data, registry);
  factory StatusRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      StatusRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'StatusRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'linuxcnc_ws'),
      createEmptyInstance: StatusRequest.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'type')
    ..pPS(2, _omitFieldNames ? '' : 'pinned_names')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  StatusRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  StatusRequest copyWith(void Function(StatusRequest) updates) =>
      super.copyWith((message) => updates(message as StatusRequest))
          as StatusRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use StatusRequest() / StatusRequest.new instead')
  static StatusRequest create() => StatusRequest._();
  static $pb.GeneratedMessage $_createMessage() => StatusRequest._();
  @$core.override
  StatusRequest createEmptyInstance() => StatusRequest._();
  @$core.pragma('dart2js:noInline')
  static StatusRequest getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<StatusRequest>(
          StatusRequest.$_createMessage);
  static StatusRequest? _defaultInstance;

  /// Always "status".
  @$pb.TagNumber(1)
  $core.String get type => $_getSZ(0);
  @$pb.TagNumber(1)
  set type($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasType() => $_has(0);
  @$pb.TagNumber(1)
  void clearType() => $_clearField(1);

  /// HAL node names the operator has pinned. The bridge samples each by
  /// name with `hal.get_value` on this display-rate poll and returns the
  /// results in [StatusSnapshot.sampled_values]. Empty when nothing
  /// HAL-backed is pinned; the bridge then samples nothing. The set is
  /// small and stable, so it rides every status request rather than a
  /// separate subscription — the bridge holds no per-session state.
  @$pb.TagNumber(2)
  $pb.PbList<$core.String> get pinnedNames => $_getList(1);
}

/// Dispatches a named command (e.g. "home" with {"joint": -1}, or "mdi"
/// with {"command": "G55"}, one RS274 line for the MDI interpreter).
class CommandRequest extends $pb.GeneratedMessage {
  factory CommandRequest({
    $core.String? type,
    $core.String? name,
    $0.Struct? args,
    $core.String? requestId,
  }) {
    final result = CommandRequest._();
    if (type != null) result.type = type;
    if (name != null) result.name = name;
    if (args != null) result.args = args;
    if (requestId != null) result.requestId = requestId;
    return result;
  }

  CommandRequest._();

  factory CommandRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      CommandRequest()..mergeFromBuffer(data, registry);
  factory CommandRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      CommandRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'CommandRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'linuxcnc_ws'),
      createEmptyInstance: CommandRequest.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'type')
    ..aOS(2, _omitFieldNames ? '' : 'name')
    ..aOM<$0.Struct>(3, _omitFieldNames ? '' : 'args',
        subBuilder: $0.Struct.$_createMessage)
    ..aOS(4, _omitFieldNames ? '' : 'request_id')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  CommandRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  CommandRequest copyWith(void Function(CommandRequest) updates) =>
      super.copyWith((message) => updates(message as CommandRequest))
          as CommandRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use CommandRequest() / CommandRequest.new instead')
  static CommandRequest create() => CommandRequest._();
  static $pb.GeneratedMessage $_createMessage() => CommandRequest._();
  @$core.override
  CommandRequest createEmptyInstance() => CommandRequest._();
  @$core.pragma('dart2js:noInline')
  static CommandRequest getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<CommandRequest>(
          CommandRequest.$_createMessage);
  static CommandRequest? _defaultInstance;

  /// Always "command".
  @$pb.TagNumber(1)
  $core.String get type => $_getSZ(0);
  @$pb.TagNumber(1)
  set type($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasType() => $_has(0);
  @$pb.TagNumber(1)
  void clearType() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.String get name => $_getSZ(1);
  @$pb.TagNumber(2)
  set name($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasName() => $_has(1);
  @$pb.TagNumber(2)
  void clearName() => $_clearField(2);

  /// Command arguments; shape is command-specific. Omitted when the
  /// command takes none.
  @$pb.TagNumber(3)
  $0.Struct get args => $_getN(2);
  @$pb.TagNumber(3)
  set args($0.Struct value) => $_setField(3, value);
  @$pb.TagNumber(3)
  $core.bool hasArgs() => $_has(2);
  @$pb.TagNumber(3)
  void clearArgs() => $_clearField(3);
  @$pb.TagNumber(3)
  $0.Struct ensureArgs() => $_ensure(2);

  /// A key the client chooses to match the bridge's answers to this
  /// request: the bridge echoes it on [CommandAck] and [BridgeError].
  /// A `home` that carries one is also answered when it completes.
  @$pb.TagNumber(4)
  $core.String get requestId => $_getSZ(3);
  @$pb.TagNumber(4)
  set requestId($core.String value) => $_setString(3, value);
  @$pb.TagNumber(4)
  $core.bool hasRequestId() => $_has(3);
  @$pb.TagNumber(4)
  void clearRequestId() => $_clearField(4);
}

/// Requests one full HAL introspection enumeration. Like [ValidateRequest]
/// this is a request/reply, not a non-blocking dispatch: the bridge walks
/// the HAL graph and replies with a [HalIntrospectReply]. The client sends
/// it at a slow rate and only while it displays the graph, so the
/// per-walk HAL-mutex cost is bounded to when the operator is looking.
class HalIntrospectRequest extends $pb.GeneratedMessage {
  factory HalIntrospectRequest({
    $core.String? type,
  }) {
    final result = HalIntrospectRequest._();
    if (type != null) result.type = type;
    return result;
  }

  HalIntrospectRequest._();

  factory HalIntrospectRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      HalIntrospectRequest()..mergeFromBuffer(data, registry);
  factory HalIntrospectRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      HalIntrospectRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'HalIntrospectRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'linuxcnc_ws'),
      createEmptyInstance: HalIntrospectRequest.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'type')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  HalIntrospectRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  HalIntrospectRequest copyWith(void Function(HalIntrospectRequest) updates) =>
      super.copyWith((message) => updates(message as HalIntrospectRequest))
          as HalIntrospectRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use HalIntrospectRequest() / HalIntrospectRequest.new instead')
  static HalIntrospectRequest create() => HalIntrospectRequest._();
  static $pb.GeneratedMessage $_createMessage() => HalIntrospectRequest._();
  @$core.override
  HalIntrospectRequest createEmptyInstance() => HalIntrospectRequest._();
  @$core.pragma('dart2js:noInline')
  static HalIntrospectRequest getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<HalIntrospectRequest>(
          HalIntrospectRequest.$_createMessage);
  static HalIntrospectRequest? _defaultInstance;

  /// Always "hal_introspect".
  @$pb.TagNumber(1)
  $core.String get type => $_getSZ(0);
  @$pb.TagNumber(1)
  set type($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasType() => $_has(0);
  @$pb.TagNumber(1)
  void clearType() => $_clearField(1);
}

/// Requests the interpreter's stored parameters. The bridge replies with
/// a [ParametersReply].
class ParametersRequest extends $pb.GeneratedMessage {
  factory ParametersRequest({
    $core.String? type,
  }) {
    final result = ParametersRequest._();
    if (type != null) result.type = type;
    return result;
  }

  ParametersRequest._();

  factory ParametersRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ParametersRequest()..mergeFromBuffer(data, registry);
  factory ParametersRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ParametersRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'ParametersRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'linuxcnc_ws'),
      createEmptyInstance: ParametersRequest.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'type')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ParametersRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ParametersRequest copyWith(void Function(ParametersRequest) updates) =>
      super.copyWith((message) => updates(message as ParametersRequest))
          as ParametersRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use ParametersRequest() / ParametersRequest.new instead')
  static ParametersRequest create() => ParametersRequest._();
  static $pb.GeneratedMessage $_createMessage() => ParametersRequest._();
  @$core.override
  ParametersRequest createEmptyInstance() => ParametersRequest._();
  @$core.pragma('dart2js:noInline')
  static ParametersRequest getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<ParametersRequest>(
          ParametersRequest.$_createMessage);
  static ParametersRequest? _defaultInstance;

  /// Always "parameters".
  @$pb.TagNumber(1)
  $core.String get type => $_getSZ(0);
  @$pb.TagNumber(1)
  set type($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasType() => $_has(0);
  @$pb.TagNumber(1)
  void clearType() => $_clearField(1);
}

/// Requests validation of a resident program through the controller's own
/// RS274 interpreter. The bridge replies with a [ValidationResult]. Unlike [CommandRequest] (a
/// non-blocking NML dispatch), this is a request/reply: the bridge runs
/// standalone `rs274` to completion against the live tool table and
/// parameter file before answering.
class ValidateRequest extends $pb.GeneratedMessage {
  factory ValidateRequest({
    $core.String? type,
    $core.String? path,
    $core.String? requestId,
  }) {
    final result = ValidateRequest._();
    if (type != null) result.type = type;
    if (path != null) result.path = path;
    if (requestId != null) result.requestId = requestId;
    return result;
  }

  ValidateRequest._();

  factory ValidateRequest.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ValidateRequest()..mergeFromBuffer(data, registry);
  factory ValidateRequest.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      ValidateRequest()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'ValidateRequest',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'linuxcnc_ws'),
      createEmptyInstance: ValidateRequest.$_createMessage)
    ..aOS(1, _omitFieldNames ? '' : 'type')
    ..aOS(2, _omitFieldNames ? '' : 'path')
    ..aOS(3, _omitFieldNames ? '' : 'request_id')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ValidateRequest clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  ValidateRequest copyWith(void Function(ValidateRequest) updates) =>
      super.copyWith((message) => updates(message as ValidateRequest))
          as ValidateRequest;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use ValidateRequest() / ValidateRequest.new instead')
  static ValidateRequest create() => ValidateRequest._();
  static $pb.GeneratedMessage $_createMessage() => ValidateRequest._();
  @$core.override
  ValidateRequest createEmptyInstance() => ValidateRequest._();
  @$core.pragma('dart2js:noInline')
  static ValidateRequest getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<ValidateRequest>(
          ValidateRequest.$_createMessage);
  static ValidateRequest? _defaultInstance;

  /// Always "validate".
  @$pb.TagNumber(1)
  $core.String get type => $_getSZ(0);
  @$pb.TagNumber(1)
  set type($core.String value) => $_setString(0, value);
  @$pb.TagNumber(1)
  $core.bool hasType() => $_has(0);
  @$pb.TagNumber(1)
  void clearType() => $_clearField(1);

  /// Path of the program to validate, relative to the controller's
  /// `[DISPLAY] PROGRAM_PREFIX`, `/` separators — the same path used by
  /// the `GET /files/{path}` fetch data-plane.
  @$pb.TagNumber(2)
  $core.String get path => $_getSZ(1);
  @$pb.TagNumber(2)
  set path($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasPath() => $_has(1);
  @$pb.TagNumber(2)
  void clearPath() => $_clearField(2);

  /// A key the client chooses, unique among its requests. The bridge
  /// copies it into the [ValidationResult] or [BridgeError] that answers
  /// this request and reads nothing from it.
  @$pb.TagNumber(3)
  $core.String get requestId => $_getSZ(2);
  @$pb.TagNumber(3)
  set requestId($core.String value) => $_setString(2, value);
  @$pb.TagNumber(3)
  $core.bool hasRequestId() => $_has(2);
  @$pb.TagNumber(3)
  void clearRequestId() => $_clearField(3);
}

/// Static machine definition the LinuxCNC status channel does not carry:
/// the INI's per-axis and trajectory velocity limits. The status channel
/// reports only current and trajectory-level velocity, not the configured per-axis maxima a discrete jog needs to
/// resolve its dispatch feed, so the bridge reads them from the INI
/// (`linuxcnc.ini`) and reports them here.
///
/// Generally named for the machine-definition concept, not the single
/// field it carries today: future definition (travel, acceleration,
/// units, kinematics) extends this message additively rather than
/// reshaping the snapshot.
///
/// Velocities are machine-units/second (LinuxCNC's native INI unit); the
/// client converts to its own units. The trajectory limit is the
/// configured `[TRAJ] MAX_LINEAR_VELOCITY`, distinct from the
/// status channel's current-effective trajectory velocity.
class LinuxCncMachineDefinition extends $pb.GeneratedMessage {
  factory LinuxCncMachineDefinition({
    $core.Iterable<$core.double>? axisMaxVelocity,
    $core.double? trajMaxVelocity,
  }) {
    final result = LinuxCncMachineDefinition._();
    if (axisMaxVelocity != null) result.axisMaxVelocity.addAll(axisMaxVelocity);
    if (trajMaxVelocity != null) result.trajMaxVelocity = trajMaxVelocity;
    return result;
  }

  LinuxCncMachineDefinition._();

  factory LinuxCncMachineDefinition.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      LinuxCncMachineDefinition()..mergeFromBuffer(data, registry);
  factory LinuxCncMachineDefinition.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      LinuxCncMachineDefinition()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'LinuxCncMachineDefinition',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'linuxcnc_ws'),
      createEmptyInstance: LinuxCncMachineDefinition.$_createMessage)
    ..p<$core.double>(
        1, _omitFieldNames ? '' : 'axis_max_velocity', $pb.PbFieldType.KD)
    ..aD(2, _omitFieldNames ? '' : 'traj_max_velocity')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  LinuxCncMachineDefinition clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  LinuxCncMachineDefinition copyWith(
          void Function(LinuxCncMachineDefinition) updates) =>
      super.copyWith((message) => updates(message as LinuxCncMachineDefinition))
          as LinuxCncMachineDefinition;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use LinuxCncMachineDefinition() / LinuxCncMachineDefinition.new instead')
  static LinuxCncMachineDefinition create() => LinuxCncMachineDefinition._();
  static $pb.GeneratedMessage $_createMessage() =>
      LinuxCncMachineDefinition._();
  @$core.override
  LinuxCncMachineDefinition createEmptyInstance() =>
      LinuxCncMachineDefinition._();
  @$core.pragma('dart2js:noInline')
  static LinuxCncMachineDefinition getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<LinuxCncMachineDefinition>(
          LinuxCncMachineDefinition.$_createMessage);
  static LinuxCncMachineDefinition? _defaultInstance;

  /// Per-axis configured maximum velocity (`[AXIS_*] MAX_VELOCITY`),
  /// machine-units/second, axis order matching the stat pose. An axis
  /// whose INI entry is absent or non-numeric is omitted, so the list
  /// may be shorter than the axis count.
  @$pb.TagNumber(1)
  $pb.PbList<$core.double> get axisMaxVelocity => $_getList(0);

  /// Trajectory configured maximum linear velocity
  /// (`[TRAJ] MAX_LINEAR_VELOCITY`), machine-units/second; the per-axis
  /// fallback. Omitted when absent or non-numeric.
  @$pb.TagNumber(2)
  $core.double get trajMaxVelocity => $_getN(1);
  @$pb.TagNumber(2)
  set trajMaxVelocity($core.double value) => $_setDouble(1, value);
  @$pb.TagNumber(2)
  $core.bool hasTrajMaxVelocity() => $_has(1);
  @$pb.TagNumber(2)
  void clearTrajMaxVelocity() => $_clearField(2);
}

/// The transcribed subset of `linuxcnc.stat`. List lengths (positions,
/// homed, limit, axis/joint/spindle entries) are machine-dependent.
class LinuxCncStat extends $pb.GeneratedMessage {
  factory LinuxCncStat({
    $core.Iterable<$core.double>? actualPosition,
    $core.Iterable<$core.double>? position,
    $core.Iterable<$core.double>? g5xOffset,
    $core.int? g5xIndex,
    $core.Iterable<$core.double>? g92Offset,
    $core.Iterable<$core.double>? toolOffset,
    $core.int? taskState,
    $core.int? taskMode,
    $core.int? interpState,
    $core.int? execState,
    $core.int? motionMode,
    $core.int? state,
    $core.int? estop,
    $core.int? enabled,
    $core.int? paused,
    $core.Iterable<$core.int>? homed,
    $core.Iterable<$core.int>? limit,
    $core.int? axisMask,
    $core.int? joints,
    $core.int? spindles,
    $core.Iterable<LinuxCncAxisStat>? axis,
    $core.Iterable<LinuxCncJointStat>? joint,
    $core.Iterable<LinuxCncSpindleStat>? spindle,
    $core.double? feedrate,
    $core.double? rapidrate,
    $core.int? currentLine,
    $core.int? motionLine,
    $core.String? file,
    $core.int? echoSerialNumber,
    $core.double? linearUnits,
    $core.double? angularUnits,
    $core.String? iniFilename,
    $core.int? readLine,
    $core.int? queue,
    $core.bool? queueFull,
    $core.int? flood,
    $core.int? mist,
    $core.double? currentVel,
    $core.bool? optionalStop,
    $core.Iterable<$core.int>? gcodes,
    $core.Iterable<$core.int>? mcodes,
    $core.Iterable<$core.double>? settings,
  }) {
    final result = LinuxCncStat._();
    if (actualPosition != null) result.actualPosition.addAll(actualPosition);
    if (position != null) result.position.addAll(position);
    if (g5xOffset != null) result.g5xOffset.addAll(g5xOffset);
    if (g5xIndex != null) result.g5xIndex = g5xIndex;
    if (g92Offset != null) result.g92Offset.addAll(g92Offset);
    if (toolOffset != null) result.toolOffset.addAll(toolOffset);
    if (taskState != null) result.taskState = taskState;
    if (taskMode != null) result.taskMode = taskMode;
    if (interpState != null) result.interpState = interpState;
    if (execState != null) result.execState = execState;
    if (motionMode != null) result.motionMode = motionMode;
    if (state != null) result.state = state;
    if (estop != null) result.estop = estop;
    if (enabled != null) result.enabled = enabled;
    if (paused != null) result.paused = paused;
    if (homed != null) result.homed.addAll(homed);
    if (limit != null) result.limit.addAll(limit);
    if (axisMask != null) result.axisMask = axisMask;
    if (joints != null) result.joints = joints;
    if (spindles != null) result.spindles = spindles;
    if (axis != null) result.axis.addAll(axis);
    if (joint != null) result.joint.addAll(joint);
    if (spindle != null) result.spindle.addAll(spindle);
    if (feedrate != null) result.feedrate = feedrate;
    if (rapidrate != null) result.rapidrate = rapidrate;
    if (currentLine != null) result.currentLine = currentLine;
    if (motionLine != null) result.motionLine = motionLine;
    if (file != null) result.file = file;
    if (echoSerialNumber != null) result.echoSerialNumber = echoSerialNumber;
    if (linearUnits != null) result.linearUnits = linearUnits;
    if (angularUnits != null) result.angularUnits = angularUnits;
    if (iniFilename != null) result.iniFilename = iniFilename;
    if (readLine != null) result.readLine = readLine;
    if (queue != null) result.queue = queue;
    if (queueFull != null) result.queueFull = queueFull;
    if (flood != null) result.flood = flood;
    if (mist != null) result.mist = mist;
    if (currentVel != null) result.currentVel = currentVel;
    if (optionalStop != null) result.optionalStop = optionalStop;
    if (gcodes != null) result.gcodes.addAll(gcodes);
    if (mcodes != null) result.mcodes.addAll(mcodes);
    if (settings != null) result.settings.addAll(settings);
    return result;
  }

  LinuxCncStat._();

  factory LinuxCncStat.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      LinuxCncStat()..mergeFromBuffer(data, registry);
  factory LinuxCncStat.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      LinuxCncStat()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'LinuxCncStat',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'linuxcnc_ws'),
      createEmptyInstance: LinuxCncStat.$_createMessage)
    ..p<$core.double>(
        1, _omitFieldNames ? '' : 'actual_position', $pb.PbFieldType.KD)
    ..p<$core.double>(2, _omitFieldNames ? '' : 'position', $pb.PbFieldType.KD)
    ..p<$core.double>(
        3, _omitFieldNames ? '' : 'g5x_offset', $pb.PbFieldType.KD)
    ..aI(4, _omitFieldNames ? '' : 'g5x_index')
    ..p<$core.double>(
        5, _omitFieldNames ? '' : 'g92_offset', $pb.PbFieldType.KD)
    ..p<$core.double>(
        6, _omitFieldNames ? '' : 'tool_offset', $pb.PbFieldType.KD)
    ..aI(7, _omitFieldNames ? '' : 'task_state')
    ..aI(8, _omitFieldNames ? '' : 'task_mode')
    ..aI(9, _omitFieldNames ? '' : 'interp_state')
    ..aI(10, _omitFieldNames ? '' : 'exec_state')
    ..aI(11, _omitFieldNames ? '' : 'motion_mode')
    ..aI(12, _omitFieldNames ? '' : 'state')
    ..aI(13, _omitFieldNames ? '' : 'estop')
    ..aI(14, _omitFieldNames ? '' : 'enabled')
    ..aI(15, _omitFieldNames ? '' : 'paused')
    ..p<$core.int>(16, _omitFieldNames ? '' : 'homed', $pb.PbFieldType.K3)
    ..p<$core.int>(17, _omitFieldNames ? '' : 'limit', $pb.PbFieldType.K3)
    ..aI(18, _omitFieldNames ? '' : 'axis_mask')
    ..aI(19, _omitFieldNames ? '' : 'joints')
    ..aI(20, _omitFieldNames ? '' : 'spindles')
    ..pPM<LinuxCncAxisStat>(21, _omitFieldNames ? '' : 'axis',
        subBuilder: LinuxCncAxisStat.$_createMessage)
    ..pPM<LinuxCncJointStat>(22, _omitFieldNames ? '' : 'joint',
        subBuilder: LinuxCncJointStat.$_createMessage)
    ..pPM<LinuxCncSpindleStat>(23, _omitFieldNames ? '' : 'spindle',
        subBuilder: LinuxCncSpindleStat.$_createMessage)
    ..aD(24, _omitFieldNames ? '' : 'feedrate')
    ..aD(25, _omitFieldNames ? '' : 'rapidrate')
    ..aI(26, _omitFieldNames ? '' : 'current_line')
    ..aI(27, _omitFieldNames ? '' : 'motion_line')
    ..aOS(28, _omitFieldNames ? '' : 'file')
    ..aI(29, _omitFieldNames ? '' : 'echo_serial_number')
    ..aD(30, _omitFieldNames ? '' : 'linear_units')
    ..aD(31, _omitFieldNames ? '' : 'angular_units')
    ..aOS(32, _omitFieldNames ? '' : 'ini_filename')
    ..aI(33, _omitFieldNames ? '' : 'read_line')
    ..aI(34, _omitFieldNames ? '' : 'queue')
    ..aOB(35, _omitFieldNames ? '' : 'queue_full')
    ..aI(36, _omitFieldNames ? '' : 'flood')
    ..aI(37, _omitFieldNames ? '' : 'mist')
    ..aD(38, _omitFieldNames ? '' : 'current_vel')
    ..aOB(39, _omitFieldNames ? '' : 'optional_stop')
    ..p<$core.int>(40, _omitFieldNames ? '' : 'gcodes', $pb.PbFieldType.K3)
    ..p<$core.int>(41, _omitFieldNames ? '' : 'mcodes', $pb.PbFieldType.K3)
    ..p<$core.double>(42, _omitFieldNames ? '' : 'settings', $pb.PbFieldType.KD)
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  LinuxCncStat clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  LinuxCncStat copyWith(void Function(LinuxCncStat) updates) =>
      super.copyWith((message) => updates(message as LinuxCncStat))
          as LinuxCncStat;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use LinuxCncStat() / LinuxCncStat.new instead')
  static LinuxCncStat create() => LinuxCncStat._();
  static $pb.GeneratedMessage $_createMessage() => LinuxCncStat._();
  @$core.override
  LinuxCncStat createEmptyInstance() => LinuxCncStat._();
  @$core.pragma('dart2js:noInline')
  static LinuxCncStat getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<LinuxCncStat>(
          LinuxCncStat.$_createMessage);
  static LinuxCncStat? _defaultInstance;

  /// Positions and offsets.
  @$pb.TagNumber(1)
  $pb.PbList<$core.double> get actualPosition => $_getList(0);

  @$pb.TagNumber(2)
  $pb.PbList<$core.double> get position => $_getList(1);

  @$pb.TagNumber(3)
  $pb.PbList<$core.double> get g5xOffset => $_getList(2);

  @$pb.TagNumber(4)
  $core.int get g5xIndex => $_getIZ(3);
  @$pb.TagNumber(4)
  set g5xIndex($core.int value) => $_setSignedInt32(3, value);
  @$pb.TagNumber(4)
  $core.bool hasG5xIndex() => $_has(3);
  @$pb.TagNumber(4)
  void clearG5xIndex() => $_clearField(4);

  @$pb.TagNumber(5)
  $pb.PbList<$core.double> get g92Offset => $_getList(4);

  @$pb.TagNumber(6)
  $pb.PbList<$core.double> get toolOffset => $_getList(5);

  /// Task / interpreter / execution state (raw NML values).
  @$pb.TagNumber(7)
  $core.int get taskState => $_getIZ(6);
  @$pb.TagNumber(7)
  set taskState($core.int value) => $_setSignedInt32(6, value);
  @$pb.TagNumber(7)
  $core.bool hasTaskState() => $_has(6);
  @$pb.TagNumber(7)
  void clearTaskState() => $_clearField(7);

  @$pb.TagNumber(8)
  $core.int get taskMode => $_getIZ(7);
  @$pb.TagNumber(8)
  set taskMode($core.int value) => $_setSignedInt32(7, value);
  @$pb.TagNumber(8)
  $core.bool hasTaskMode() => $_has(7);
  @$pb.TagNumber(8)
  void clearTaskMode() => $_clearField(8);

  @$pb.TagNumber(9)
  $core.int get interpState => $_getIZ(8);
  @$pb.TagNumber(9)
  set interpState($core.int value) => $_setSignedInt32(8, value);
  @$pb.TagNumber(9)
  $core.bool hasInterpState() => $_has(8);
  @$pb.TagNumber(9)
  void clearInterpState() => $_clearField(9);

  @$pb.TagNumber(10)
  $core.int get execState => $_getIZ(9);
  @$pb.TagNumber(10)
  set execState($core.int value) => $_setSignedInt32(9, value);
  @$pb.TagNumber(10)
  $core.bool hasExecState() => $_has(9);
  @$pb.TagNumber(10)
  void clearExecState() => $_clearField(10);

  @$pb.TagNumber(11)
  $core.int get motionMode => $_getIZ(10);
  @$pb.TagNumber(11)
  set motionMode($core.int value) => $_setSignedInt32(10, value);
  @$pb.TagNumber(11)
  $core.bool hasMotionMode() => $_has(10);
  @$pb.TagNumber(11)
  void clearMotionMode() => $_clearField(11);

  @$pb.TagNumber(12)
  $core.int get state => $_getIZ(11);
  @$pb.TagNumber(12)
  set state($core.int value) => $_setSignedInt32(11, value);
  @$pb.TagNumber(12)
  $core.bool hasState() => $_has(11);
  @$pb.TagNumber(12)
  void clearState() => $_clearField(12);

  @$pb.TagNumber(13)
  $core.int get estop => $_getIZ(12);
  @$pb.TagNumber(13)
  set estop($core.int value) => $_setSignedInt32(12, value);
  @$pb.TagNumber(13)
  $core.bool hasEstop() => $_has(12);
  @$pb.TagNumber(13)
  void clearEstop() => $_clearField(13);

  @$pb.TagNumber(14)
  $core.int get enabled => $_getIZ(13);
  @$pb.TagNumber(14)
  set enabled($core.int value) => $_setSignedInt32(13, value);
  @$pb.TagNumber(14)
  $core.bool hasEnabled() => $_has(13);
  @$pb.TagNumber(14)
  void clearEnabled() => $_clearField(14);

  @$pb.TagNumber(15)
  $core.int get paused => $_getIZ(14);
  @$pb.TagNumber(15)
  set paused($core.int value) => $_setSignedInt32(14, value);
  @$pb.TagNumber(15)
  $core.bool hasPaused() => $_has(14);
  @$pb.TagNumber(15)
  void clearPaused() => $_clearField(15);

  /// Homing and limits (per joint).
  @$pb.TagNumber(16)
  $pb.PbList<$core.int> get homed => $_getList(15);

  @$pb.TagNumber(17)
  $pb.PbList<$core.int> get limit => $_getList(16);

  /// Axis / joint / spindle structure.
  @$pb.TagNumber(18)
  $core.int get axisMask => $_getIZ(17);
  @$pb.TagNumber(18)
  set axisMask($core.int value) => $_setSignedInt32(17, value);
  @$pb.TagNumber(18)
  $core.bool hasAxisMask() => $_has(17);
  @$pb.TagNumber(18)
  void clearAxisMask() => $_clearField(18);

  @$pb.TagNumber(19)
  $core.int get joints => $_getIZ(18);
  @$pb.TagNumber(19)
  set joints($core.int value) => $_setSignedInt32(18, value);
  @$pb.TagNumber(19)
  $core.bool hasJoints() => $_has(18);
  @$pb.TagNumber(19)
  void clearJoints() => $_clearField(19);

  @$pb.TagNumber(20)
  $core.int get spindles => $_getIZ(19);
  @$pb.TagNumber(20)
  set spindles($core.int value) => $_setSignedInt32(19, value);
  @$pb.TagNumber(20)
  $core.bool hasSpindles() => $_has(19);
  @$pb.TagNumber(20)
  void clearSpindles() => $_clearField(20);

  @$pb.TagNumber(21)
  $pb.PbList<LinuxCncAxisStat> get axis => $_getList(20);

  @$pb.TagNumber(22)
  $pb.PbList<LinuxCncJointStat> get joint => $_getList(21);

  @$pb.TagNumber(23)
  $pb.PbList<LinuxCncSpindleStat> get spindle => $_getList(22);

  /// Overrides and rates.
  @$pb.TagNumber(24)
  $core.double get feedrate => $_getN(23);
  @$pb.TagNumber(24)
  set feedrate($core.double value) => $_setDouble(23, value);
  @$pb.TagNumber(24)
  $core.bool hasFeedrate() => $_has(23);
  @$pb.TagNumber(24)
  void clearFeedrate() => $_clearField(24);

  @$pb.TagNumber(25)
  $core.double get rapidrate => $_getN(24);
  @$pb.TagNumber(25)
  set rapidrate($core.double value) => $_setDouble(24, value);
  @$pb.TagNumber(25)
  $core.bool hasRapidrate() => $_has(24);
  @$pb.TagNumber(25)
  void clearRapidrate() => $_clearField(25);

  /// Program progress.
  @$pb.TagNumber(26)
  $core.int get currentLine => $_getIZ(25);
  @$pb.TagNumber(26)
  set currentLine($core.int value) => $_setSignedInt32(25, value);
  @$pb.TagNumber(26)
  $core.bool hasCurrentLine() => $_has(25);
  @$pb.TagNumber(26)
  void clearCurrentLine() => $_clearField(26);

  @$pb.TagNumber(27)
  $core.int get motionLine => $_getIZ(26);
  @$pb.TagNumber(27)
  set motionLine($core.int value) => $_setSignedInt32(26, value);
  @$pb.TagNumber(27)
  $core.bool hasMotionLine() => $_has(26);
  @$pb.TagNumber(27)
  void clearMotionLine() => $_clearField(27);

  @$pb.TagNumber(28)
  $core.String get file => $_getSZ(27);
  @$pb.TagNumber(28)
  set file($core.String value) => $_setString(27, value);
  @$pb.TagNumber(28)
  $core.bool hasFile() => $_has(27);
  @$pb.TagNumber(28)
  void clearFile() => $_clearField(28);

  /// Command correlation and machine identity.
  @$pb.TagNumber(29)
  $core.int get echoSerialNumber => $_getIZ(28);
  @$pb.TagNumber(29)
  set echoSerialNumber($core.int value) => $_setSignedInt32(28, value);
  @$pb.TagNumber(29)
  $core.bool hasEchoSerialNumber() => $_has(28);
  @$pb.TagNumber(29)
  void clearEchoSerialNumber() => $_clearField(29);

  @$pb.TagNumber(30)
  $core.double get linearUnits => $_getN(29);
  @$pb.TagNumber(30)
  set linearUnits($core.double value) => $_setDouble(29, value);
  @$pb.TagNumber(30)
  $core.bool hasLinearUnits() => $_has(29);
  @$pb.TagNumber(30)
  void clearLinearUnits() => $_clearField(30);

  @$pb.TagNumber(31)
  $core.double get angularUnits => $_getN(30);
  @$pb.TagNumber(31)
  set angularUnits($core.double value) => $_setDouble(30, value);
  @$pb.TagNumber(31)
  $core.bool hasAngularUnits() => $_has(30);
  @$pb.TagNumber(31)
  void clearAngularUnits() => $_clearField(31);

  @$pb.TagNumber(32)
  $core.String get iniFilename => $_getSZ(31);
  @$pb.TagNumber(32)
  set iniFilename($core.String value) => $_setString(31, value);
  @$pb.TagNumber(32)
  $core.bool hasIniFilename() => $_has(31);
  @$pb.TagNumber(32)
  void clearIniFilename() => $_clearField(32);

  /// Interpreter read frontier and trajectory-planner depth.
  /// `read_line` is the line the RS274NGC interpreter is currently
  /// READING — it leads `current_line` (executing) and `motion_line`
  /// (motion executing), since the interpreter reads ahead. `queue` is
  /// the current trajectory-planner queue size; `queue_full` flags that
  /// the planner queue is full. (Appended numbers — existing field
  /// numbers are never renumbered.)
  @$pb.TagNumber(33)
  $core.int get readLine => $_getIZ(32);
  @$pb.TagNumber(33)
  set readLine($core.int value) => $_setSignedInt32(32, value);
  @$pb.TagNumber(33)
  $core.bool hasReadLine() => $_has(32);
  @$pb.TagNumber(33)
  void clearReadLine() => $_clearField(33);

  @$pb.TagNumber(34)
  $core.int get queue => $_getIZ(33);
  @$pb.TagNumber(34)
  set queue($core.int value) => $_setSignedInt32(33, value);
  @$pb.TagNumber(34)
  $core.bool hasQueue() => $_has(33);
  @$pb.TagNumber(34)
  void clearQueue() => $_clearField(34);

  @$pb.TagNumber(35)
  $core.bool get queueFull => $_getBF(34);
  @$pb.TagNumber(35)
  set queueFull($core.bool value) => $_setBool(34, value);
  @$pb.TagNumber(35)
  $core.bool hasQueueFull() => $_has(34);
  @$pb.TagNumber(35)
  void clearQueueFull() => $_clearField(35);

  /// Coolant state (1 = on): the controller's actual coolant outputs,
  /// which a client reads back after a manual flood or mist toggle.
  @$pb.TagNumber(36)
  $core.int get flood => $_getIZ(35);
  @$pb.TagNumber(36)
  set flood($core.int value) => $_setSignedInt32(35, value);
  @$pb.TagNumber(36)
  $core.bool hasFlood() => $_has(35);
  @$pb.TagNumber(36)
  void clearFlood() => $_clearField(36);

  @$pb.TagNumber(37)
  $core.int get mist => $_getIZ(36);
  @$pb.TagNumber(37)
  set mist($core.int value) => $_setSignedInt32(36, value);
  @$pb.TagNumber(37)
  $core.bool hasMist() => $_has(36);
  @$pb.TagNumber(37)
  void clearMist() => $_clearField(37);

  /// Actual trajectory velocity, user units per second. LinuxCNC reports
  /// no feed rate per minute, so a client showing a live feed readout
  /// scales this by 60 and by `linear_units`.
  @$pb.TagNumber(38)
  $core.double get currentVel => $_getN(37);
  @$pb.TagNumber(38)
  set currentVel($core.double value) => $_setDouble(37, value);
  @$pb.TagNumber(38)
  $core.bool hasCurrentVel() => $_has(37);
  @$pb.TagNumber(38)
  void clearCurrentVel() => $_clearField(38);

  /// Whether the optional-stop switch is on: an `M1` holds execution only
  /// while it is. A client placing the cursor at a hold needs it to tell an
  /// `M1` that held from one that was passed over.
  @$pb.TagNumber(39)
  $core.bool get optionalStop => $_getBF(38);
  @$pb.TagNumber(39)
  set optionalStop($core.bool value) => $_setBool(38, value);
  @$pb.TagNumber(39)
  $core.bool hasOptionalStop() => $_has(38);
  @$pb.TagNumber(39)
  void clearOptionalStop() => $_clearField(39);

  /// The interpreter's modal state, as `linuxcnc.stat` reports it. Slot 0
  /// of `gcodes` and of `mcodes` is the interpreter's sequence number, not
  /// a code. Each later `gcodes` slot holds one modal group's active G-code
  /// as its number times ten (10 = G1, 430 = G43, 923 = G92.3), or -1 for
  /// a group with no active code. Each later `mcodes` slot holds an active
  /// M-code's number unscaled, or -1. `settings` is the sequence number,
  /// the feed rate, the spindle speed, and the G64 P and Q tolerances. A
  /// client compares a program's assumptions with these, as grblHAL's
  /// `$G` answer serves.
  @$pb.TagNumber(40)
  $pb.PbList<$core.int> get gcodes => $_getList(39);

  @$pb.TagNumber(41)
  $pb.PbList<$core.int> get mcodes => $_getList(40);

  @$pb.TagNumber(42)
  $pb.PbList<$core.double> get settings => $_getList(41);
}

/// Per-axis status (`stat.axis` entries).
class LinuxCncAxisStat extends $pb.GeneratedMessage {
  factory LinuxCncAxisStat({
    $core.double? minPositionLimit,
    $core.double? maxPositionLimit,
    $core.double? velocity,
  }) {
    final result = LinuxCncAxisStat._();
    if (minPositionLimit != null) result.minPositionLimit = minPositionLimit;
    if (maxPositionLimit != null) result.maxPositionLimit = maxPositionLimit;
    if (velocity != null) result.velocity = velocity;
    return result;
  }

  LinuxCncAxisStat._();

  factory LinuxCncAxisStat.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      LinuxCncAxisStat()..mergeFromBuffer(data, registry);
  factory LinuxCncAxisStat.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      LinuxCncAxisStat()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'LinuxCncAxisStat',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'linuxcnc_ws'),
      createEmptyInstance: LinuxCncAxisStat.$_createMessage)
    ..aD(1, _omitFieldNames ? '' : 'min_position_limit')
    ..aD(2, _omitFieldNames ? '' : 'max_position_limit')
    ..aD(3, _omitFieldNames ? '' : 'velocity')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  LinuxCncAxisStat clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  LinuxCncAxisStat copyWith(void Function(LinuxCncAxisStat) updates) =>
      super.copyWith((message) => updates(message as LinuxCncAxisStat))
          as LinuxCncAxisStat;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use LinuxCncAxisStat() / LinuxCncAxisStat.new instead')
  static LinuxCncAxisStat create() => LinuxCncAxisStat._();
  static $pb.GeneratedMessage $_createMessage() => LinuxCncAxisStat._();
  @$core.override
  LinuxCncAxisStat createEmptyInstance() => LinuxCncAxisStat._();
  @$core.pragma('dart2js:noInline')
  static LinuxCncAxisStat getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<LinuxCncAxisStat>(
          LinuxCncAxisStat.$_createMessage);
  static LinuxCncAxisStat? _defaultInstance;

  @$pb.TagNumber(1)
  $core.double get minPositionLimit => $_getN(0);
  @$pb.TagNumber(1)
  set minPositionLimit($core.double value) => $_setDouble(0, value);
  @$pb.TagNumber(1)
  $core.bool hasMinPositionLimit() => $_has(0);
  @$pb.TagNumber(1)
  void clearMinPositionLimit() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.double get maxPositionLimit => $_getN(1);
  @$pb.TagNumber(2)
  set maxPositionLimit($core.double value) => $_setDouble(1, value);
  @$pb.TagNumber(2)
  $core.bool hasMaxPositionLimit() => $_has(1);
  @$pb.TagNumber(2)
  void clearMaxPositionLimit() => $_clearField(2);

  @$pb.TagNumber(3)
  $core.double get velocity => $_getN(2);
  @$pb.TagNumber(3)
  set velocity($core.double value) => $_setDouble(2, value);
  @$pb.TagNumber(3)
  $core.bool hasVelocity() => $_has(2);
  @$pb.TagNumber(3)
  void clearVelocity() => $_clearField(3);
}

/// Per-joint status (`stat.joint` entries). The wire name "jointType"
/// is LinuxCNC's own key, not a camelCase translation.
class LinuxCncJointStat extends $pb.GeneratedMessage {
  factory LinuxCncJointStat({
    $core.int? homed,
    $core.int? homing,
    $core.int? inpos,
    $core.int? enabled,
    $core.int? fault,
    $core.int? jointType,
    $core.double? units,
    $core.double? velocity,
    $core.double? minPositionLimit,
    $core.double? maxPositionLimit,
    $core.int? minHardLimit,
    $core.int? maxHardLimit,
    $core.int? minSoftLimit,
    $core.int? maxSoftLimit,
    $core.int? overrideLimits,
  }) {
    final result = LinuxCncJointStat._();
    if (homed != null) result.homed = homed;
    if (homing != null) result.homing = homing;
    if (inpos != null) result.inpos = inpos;
    if (enabled != null) result.enabled = enabled;
    if (fault != null) result.fault = fault;
    if (jointType != null) result.jointType = jointType;
    if (units != null) result.units = units;
    if (velocity != null) result.velocity = velocity;
    if (minPositionLimit != null) result.minPositionLimit = minPositionLimit;
    if (maxPositionLimit != null) result.maxPositionLimit = maxPositionLimit;
    if (minHardLimit != null) result.minHardLimit = minHardLimit;
    if (maxHardLimit != null) result.maxHardLimit = maxHardLimit;
    if (minSoftLimit != null) result.minSoftLimit = minSoftLimit;
    if (maxSoftLimit != null) result.maxSoftLimit = maxSoftLimit;
    if (overrideLimits != null) result.overrideLimits = overrideLimits;
    return result;
  }

  LinuxCncJointStat._();

  factory LinuxCncJointStat.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      LinuxCncJointStat()..mergeFromBuffer(data, registry);
  factory LinuxCncJointStat.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      LinuxCncJointStat()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'LinuxCncJointStat',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'linuxcnc_ws'),
      createEmptyInstance: LinuxCncJointStat.$_createMessage)
    ..aI(1, _omitFieldNames ? '' : 'homed')
    ..aI(2, _omitFieldNames ? '' : 'homing')
    ..aI(3, _omitFieldNames ? '' : 'inpos')
    ..aI(4, _omitFieldNames ? '' : 'enabled')
    ..aI(5, _omitFieldNames ? '' : 'fault')
    ..aI(6, _omitFieldNames ? '' : 'jointType')
    ..aD(7, _omitFieldNames ? '' : 'units')
    ..aD(8, _omitFieldNames ? '' : 'velocity')
    ..aD(9, _omitFieldNames ? '' : 'min_position_limit')
    ..aD(10, _omitFieldNames ? '' : 'max_position_limit')
    ..aI(11, _omitFieldNames ? '' : 'min_hard_limit')
    ..aI(12, _omitFieldNames ? '' : 'max_hard_limit')
    ..aI(13, _omitFieldNames ? '' : 'min_soft_limit')
    ..aI(14, _omitFieldNames ? '' : 'max_soft_limit')
    ..aI(15, _omitFieldNames ? '' : 'override_limits')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  LinuxCncJointStat clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  LinuxCncJointStat copyWith(void Function(LinuxCncJointStat) updates) =>
      super.copyWith((message) => updates(message as LinuxCncJointStat))
          as LinuxCncJointStat;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated('Use LinuxCncJointStat() / LinuxCncJointStat.new instead')
  static LinuxCncJointStat create() => LinuxCncJointStat._();
  static $pb.GeneratedMessage $_createMessage() => LinuxCncJointStat._();
  @$core.override
  LinuxCncJointStat createEmptyInstance() => LinuxCncJointStat._();
  @$core.pragma('dart2js:noInline')
  static LinuxCncJointStat getDefault() =>
      _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<LinuxCncJointStat>(
          LinuxCncJointStat.$_createMessage);
  static LinuxCncJointStat? _defaultInstance;

  @$pb.TagNumber(1)
  $core.int get homed => $_getIZ(0);
  @$pb.TagNumber(1)
  set homed($core.int value) => $_setSignedInt32(0, value);
  @$pb.TagNumber(1)
  $core.bool hasHomed() => $_has(0);
  @$pb.TagNumber(1)
  void clearHomed() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.int get homing => $_getIZ(1);
  @$pb.TagNumber(2)
  set homing($core.int value) => $_setSignedInt32(1, value);
  @$pb.TagNumber(2)
  $core.bool hasHoming() => $_has(1);
  @$pb.TagNumber(2)
  void clearHoming() => $_clearField(2);

  @$pb.TagNumber(3)
  $core.int get inpos => $_getIZ(2);
  @$pb.TagNumber(3)
  set inpos($core.int value) => $_setSignedInt32(2, value);
  @$pb.TagNumber(3)
  $core.bool hasInpos() => $_has(2);
  @$pb.TagNumber(3)
  void clearInpos() => $_clearField(3);

  @$pb.TagNumber(4)
  $core.int get enabled => $_getIZ(3);
  @$pb.TagNumber(4)
  set enabled($core.int value) => $_setSignedInt32(3, value);
  @$pb.TagNumber(4)
  $core.bool hasEnabled() => $_has(3);
  @$pb.TagNumber(4)
  void clearEnabled() => $_clearField(4);

  @$pb.TagNumber(5)
  $core.int get fault => $_getIZ(4);
  @$pb.TagNumber(5)
  set fault($core.int value) => $_setSignedInt32(4, value);
  @$pb.TagNumber(5)
  $core.bool hasFault() => $_has(4);
  @$pb.TagNumber(5)
  void clearFault() => $_clearField(5);

  @$pb.TagNumber(6)
  $core.int get jointType => $_getIZ(5);
  @$pb.TagNumber(6)
  set jointType($core.int value) => $_setSignedInt32(5, value);
  @$pb.TagNumber(6)
  $core.bool hasJointType() => $_has(5);
  @$pb.TagNumber(6)
  void clearJointType() => $_clearField(6);

  @$pb.TagNumber(7)
  $core.double get units => $_getN(6);
  @$pb.TagNumber(7)
  set units($core.double value) => $_setDouble(6, value);
  @$pb.TagNumber(7)
  $core.bool hasUnits() => $_has(6);
  @$pb.TagNumber(7)
  void clearUnits() => $_clearField(7);

  @$pb.TagNumber(8)
  $core.double get velocity => $_getN(7);
  @$pb.TagNumber(8)
  set velocity($core.double value) => $_setDouble(7, value);
  @$pb.TagNumber(8)
  $core.bool hasVelocity() => $_has(7);
  @$pb.TagNumber(8)
  void clearVelocity() => $_clearField(8);

  @$pb.TagNumber(9)
  $core.double get minPositionLimit => $_getN(8);
  @$pb.TagNumber(9)
  set minPositionLimit($core.double value) => $_setDouble(8, value);
  @$pb.TagNumber(9)
  $core.bool hasMinPositionLimit() => $_has(8);
  @$pb.TagNumber(9)
  void clearMinPositionLimit() => $_clearField(9);

  @$pb.TagNumber(10)
  $core.double get maxPositionLimit => $_getN(9);
  @$pb.TagNumber(10)
  set maxPositionLimit($core.double value) => $_setDouble(9, value);
  @$pb.TagNumber(10)
  $core.bool hasMaxPositionLimit() => $_has(9);
  @$pb.TagNumber(10)
  void clearMaxPositionLimit() => $_clearField(10);

  @$pb.TagNumber(11)
  $core.int get minHardLimit => $_getIZ(10);
  @$pb.TagNumber(11)
  set minHardLimit($core.int value) => $_setSignedInt32(10, value);
  @$pb.TagNumber(11)
  $core.bool hasMinHardLimit() => $_has(10);
  @$pb.TagNumber(11)
  void clearMinHardLimit() => $_clearField(11);

  @$pb.TagNumber(12)
  $core.int get maxHardLimit => $_getIZ(11);
  @$pb.TagNumber(12)
  set maxHardLimit($core.int value) => $_setSignedInt32(11, value);
  @$pb.TagNumber(12)
  $core.bool hasMaxHardLimit() => $_has(11);
  @$pb.TagNumber(12)
  void clearMaxHardLimit() => $_clearField(12);

  @$pb.TagNumber(13)
  $core.int get minSoftLimit => $_getIZ(12);
  @$pb.TagNumber(13)
  set minSoftLimit($core.int value) => $_setSignedInt32(12, value);
  @$pb.TagNumber(13)
  $core.bool hasMinSoftLimit() => $_has(12);
  @$pb.TagNumber(13)
  void clearMinSoftLimit() => $_clearField(13);

  @$pb.TagNumber(14)
  $core.int get maxSoftLimit => $_getIZ(13);
  @$pb.TagNumber(14)
  set maxSoftLimit($core.int value) => $_setSignedInt32(13, value);
  @$pb.TagNumber(14)
  $core.bool hasMaxSoftLimit() => $_has(13);
  @$pb.TagNumber(14)
  void clearMaxSoftLimit() => $_clearField(14);

  @$pb.TagNumber(15)
  $core.int get overrideLimits => $_getIZ(14);
  @$pb.TagNumber(15)
  set overrideLimits($core.int value) => $_setSignedInt32(14, value);
  @$pb.TagNumber(15)
  $core.bool hasOverrideLimits() => $_has(14);
  @$pb.TagNumber(15)
  void clearOverrideLimits() => $_clearField(15);
}

/// Per-spindle status (`stat.spindle` entries).
class LinuxCncSpindleStat extends $pb.GeneratedMessage {
  factory LinuxCncSpindleStat({
    $core.double? speed,
    $core.int? direction,
    $core.int? enabled,
    $core.int? brake,
    $core.double? override,
    $core.int? overrideEnabled,
    $core.int? orientFault,
    $core.int? orientState,
  }) {
    final result = LinuxCncSpindleStat._();
    if (speed != null) result.speed = speed;
    if (direction != null) result.direction = direction;
    if (enabled != null) result.enabled = enabled;
    if (brake != null) result.brake = brake;
    if (override != null) result.override = override;
    if (overrideEnabled != null) result.overrideEnabled = overrideEnabled;
    if (orientFault != null) result.orientFault = orientFault;
    if (orientState != null) result.orientState = orientState;
    return result;
  }

  LinuxCncSpindleStat._();

  factory LinuxCncSpindleStat.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      LinuxCncSpindleStat()..mergeFromBuffer(data, registry);
  factory LinuxCncSpindleStat.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      LinuxCncSpindleStat()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'LinuxCncSpindleStat',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'linuxcnc_ws'),
      createEmptyInstance: LinuxCncSpindleStat.$_createMessage)
    ..aD(1, _omitFieldNames ? '' : 'speed')
    ..aI(2, _omitFieldNames ? '' : 'direction')
    ..aI(3, _omitFieldNames ? '' : 'enabled')
    ..aI(4, _omitFieldNames ? '' : 'brake')
    ..aD(5, _omitFieldNames ? '' : 'override')
    ..aI(6, _omitFieldNames ? '' : 'override_enabled')
    ..aI(8, _omitFieldNames ? '' : 'orient_fault')
    ..aI(9, _omitFieldNames ? '' : 'orient_state')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  LinuxCncSpindleStat clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  LinuxCncSpindleStat copyWith(void Function(LinuxCncSpindleStat) updates) =>
      super.copyWith((message) => updates(message as LinuxCncSpindleStat))
          as LinuxCncSpindleStat;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core
      .Deprecated('Use LinuxCncSpindleStat() / LinuxCncSpindleStat.new instead')
  static LinuxCncSpindleStat create() => LinuxCncSpindleStat._();
  static $pb.GeneratedMessage $_createMessage() => LinuxCncSpindleStat._();
  @$core.override
  LinuxCncSpindleStat createEmptyInstance() => LinuxCncSpindleStat._();
  @$core.pragma('dart2js:noInline')
  static LinuxCncSpindleStat getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<LinuxCncSpindleStat>(
          LinuxCncSpindleStat.$_createMessage);
  static LinuxCncSpindleStat? _defaultInstance;

  @$pb.TagNumber(1)
  $core.double get speed => $_getN(0);
  @$pb.TagNumber(1)
  set speed($core.double value) => $_setDouble(0, value);
  @$pb.TagNumber(1)
  $core.bool hasSpeed() => $_has(0);
  @$pb.TagNumber(1)
  void clearSpeed() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.int get direction => $_getIZ(1);
  @$pb.TagNumber(2)
  set direction($core.int value) => $_setSignedInt32(1, value);
  @$pb.TagNumber(2)
  $core.bool hasDirection() => $_has(1);
  @$pb.TagNumber(2)
  void clearDirection() => $_clearField(2);

  @$pb.TagNumber(3)
  $core.int get enabled => $_getIZ(2);
  @$pb.TagNumber(3)
  set enabled($core.int value) => $_setSignedInt32(2, value);
  @$pb.TagNumber(3)
  $core.bool hasEnabled() => $_has(2);
  @$pb.TagNumber(3)
  void clearEnabled() => $_clearField(3);

  @$pb.TagNumber(4)
  $core.int get brake => $_getIZ(3);
  @$pb.TagNumber(4)
  set brake($core.int value) => $_setSignedInt32(3, value);
  @$pb.TagNumber(4)
  $core.bool hasBrake() => $_has(3);
  @$pb.TagNumber(4)
  void clearBrake() => $_clearField(4);

  @$pb.TagNumber(5)
  $core.double get override => $_getN(4);
  @$pb.TagNumber(5)
  set override($core.double value) => $_setDouble(4, value);
  @$pb.TagNumber(5)
  $core.bool hasOverride() => $_has(4);
  @$pb.TagNumber(5)
  void clearOverride() => $_clearField(5);

  @$pb.TagNumber(6)
  $core.int get overrideEnabled => $_getIZ(5);
  @$pb.TagNumber(6)
  set overrideEnabled($core.int value) => $_setSignedInt32(5, value);
  @$pb.TagNumber(6)
  $core.bool hasOverrideEnabled() => $_has(5);
  @$pb.TagNumber(6)
  void clearOverrideEnabled() => $_clearField(6);

  @$pb.TagNumber(8)
  $core.int get orientFault => $_getIZ(6);
  @$pb.TagNumber(8)
  set orientFault($core.int value) => $_setSignedInt32(6, value);
  @$pb.TagNumber(8)
  $core.bool hasOrientFault() => $_has(6);
  @$pb.TagNumber(8)
  void clearOrientFault() => $_clearField(8);

  @$pb.TagNumber(9)
  $core.int get orientState => $_getIZ(7);
  @$pb.TagNumber(9)
  set orientState($core.int value) => $_setSignedInt32(7, value);
  @$pb.TagNumber(9)
  $core.bool hasOrientState() => $_has(7);
  @$pb.TagNumber(9)
  void clearOrientState() => $_clearField(9);
}

/// One operator/error message drained from LinuxCNC's error channel
/// into a status reply. Kind values are NML message kinds (nml_oi.hh).
class LinuxCncErrorMessage extends $pb.GeneratedMessage {
  factory LinuxCncErrorMessage({
    $core.int? kind,
    $core.String? text,
  }) {
    final result = LinuxCncErrorMessage._();
    if (kind != null) result.kind = kind;
    if (text != null) result.text = text;
    return result;
  }

  LinuxCncErrorMessage._();

  factory LinuxCncErrorMessage.fromBuffer($core.List<$core.int> data,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      LinuxCncErrorMessage()..mergeFromBuffer(data, registry);
  factory LinuxCncErrorMessage.fromJson($core.String json,
          [$pb.ExtensionRegistry registry = $pb.ExtensionRegistry.EMPTY]) =>
      LinuxCncErrorMessage()..mergeFromJson(json, registry);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(
      _omitMessageNames ? '' : 'LinuxCncErrorMessage',
      package: const $pb.PackageName(_omitMessageNames ? '' : 'linuxcnc_ws'),
      createEmptyInstance: LinuxCncErrorMessage.$_createMessage)
    ..aI(1, _omitFieldNames ? '' : 'kind')
    ..aOS(2, _omitFieldNames ? '' : 'text')
    ..hasRequiredFields = false;

  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  LinuxCncErrorMessage clone() => deepCopy();
  @$core.Deprecated('See https://github.com/google/protobuf.dart/issues/998.')
  LinuxCncErrorMessage copyWith(void Function(LinuxCncErrorMessage) updates) =>
      super.copyWith((message) => updates(message as LinuxCncErrorMessage))
          as LinuxCncErrorMessage;

  @$core.override
  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  @$core.Deprecated(
      'Use LinuxCncErrorMessage() / LinuxCncErrorMessage.new instead')
  static LinuxCncErrorMessage create() => LinuxCncErrorMessage._();
  static $pb.GeneratedMessage $_createMessage() => LinuxCncErrorMessage._();
  @$core.override
  LinuxCncErrorMessage createEmptyInstance() => LinuxCncErrorMessage._();
  @$core.pragma('dart2js:noInline')
  static LinuxCncErrorMessage getDefault() => _defaultInstance ??=
      $pb.GeneratedMessage.$_defaultFor<LinuxCncErrorMessage>(
          LinuxCncErrorMessage.$_createMessage);
  static LinuxCncErrorMessage? _defaultInstance;

  @$pb.TagNumber(1)
  $core.int get kind => $_getIZ(0);
  @$pb.TagNumber(1)
  set kind($core.int value) => $_setSignedInt32(0, value);
  @$pb.TagNumber(1)
  $core.bool hasKind() => $_has(0);
  @$pb.TagNumber(1)
  void clearKind() => $_clearField(1);

  @$pb.TagNumber(2)
  $core.String get text => $_getSZ(1);
  @$pb.TagNumber(2)
  set text($core.String value) => $_setString(1, value);
  @$pb.TagNumber(2)
  $core.bool hasText() => $_has(1);
  @$pb.TagNumber(2)
  void clearText() => $_clearField(2);
}

const $core.bool _omitFieldNames =
    $core.bool.fromEnvironment('protobuf.omit_field_names');
const $core.bool _omitMessageNames =
    $core.bool.fromEnvironment('protobuf.omit_message_names');
