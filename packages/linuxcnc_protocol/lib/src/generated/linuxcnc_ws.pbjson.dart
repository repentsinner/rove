// This is a generated file - do not edit.
//
// Generated from linuxcnc_ws.proto.

// @dart = 3.3

// ignore_for_file: annotate_overrides, camel_case_types, comment_references
// ignore_for_file: constant_identifier_names
// ignore_for_file: curly_braces_in_flow_control_structures
// ignore_for_file: deprecated_member_use_from_same_package, library_prefixes
// ignore_for_file: non_constant_identifier_names, prefer_relative_imports
// ignore_for_file: unused_import

import 'dart:convert' as $convert;
import 'dart:core' as $core;
import 'dart:typed_data' as $typed_data;

@$core.Deprecated('Use bridgeHelloDescriptor instead')
const BridgeHello$json = {
  '1': 'BridgeHello',
  '2': [
    {'1': 'type', '3': 1, '4': 1, '5': 9, '10': 'type'},
    {'1': 'server', '3': 2, '4': 1, '5': 9, '10': 'server'},
    {'1': 'server_version', '3': 3, '4': 1, '5': 9, '10': 'server_version'},
    {'1': 'linuxcnc_version', '3': 4, '4': 1, '5': 9, '10': 'linuxcnc_version'},
    {
      '1': 'protocol_versions',
      '3': 5,
      '4': 3,
      '5': 5,
      '10': 'protocol_versions'
    },
  ],
};

/// Descriptor for `BridgeHello`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List bridgeHelloDescriptor = $convert.base64Decode(
    'CgtCcmlkZ2VIZWxsbxISCgR0eXBlGAEgASgJUgR0eXBlEhYKBnNlcnZlchgCIAEoCVIGc2Vydm'
    'VyEiYKDnNlcnZlcl92ZXJzaW9uGAMgASgJUg5zZXJ2ZXJfdmVyc2lvbhIqChBsaW51eGNuY192'
    'ZXJzaW9uGAQgASgJUhBsaW51eGNuY192ZXJzaW9uEiwKEXByb3RvY29sX3ZlcnNpb25zGAUgAy'
    'gFUhFwcm90b2NvbF92ZXJzaW9ucw==');

@$core.Deprecated('Use versionSelectedDescriptor instead')
const VersionSelected$json = {
  '1': 'VersionSelected',
  '2': [
    {'1': 'type', '3': 1, '4': 1, '5': 9, '10': 'type'},
    {'1': 'protocol_version', '3': 2, '4': 1, '5': 5, '10': 'protocol_version'},
  ],
};

/// Descriptor for `VersionSelected`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List versionSelectedDescriptor = $convert.base64Decode(
    'Cg9WZXJzaW9uU2VsZWN0ZWQSEgoEdHlwZRgBIAEoCVIEdHlwZRIqChBwcm90b2NvbF92ZXJzaW'
    '9uGAIgASgFUhBwcm90b2NvbF92ZXJzaW9u');

@$core.Deprecated('Use bridgeErrorDescriptor instead')
const BridgeError$json = {
  '1': 'BridgeError',
  '2': [
    {'1': 'type', '3': 1, '4': 1, '5': 9, '10': 'type'},
    {'1': 'error', '3': 2, '4': 1, '5': 9, '10': 'error'},
    {'1': 'detail', '3': 3, '4': 1, '5': 9, '9': 0, '10': 'detail', '17': true},
    {
      '1': 'protocol_versions',
      '3': 4,
      '4': 3,
      '5': 5,
      '10': 'protocol_versions'
    },
    {'1': 'request_id', '3': 5, '4': 1, '5': 9, '10': 'request_id'},
  ],
  '8': [
    {'1': '_detail'},
  ],
};

/// Descriptor for `BridgeError`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List bridgeErrorDescriptor = $convert.base64Decode(
    'CgtCcmlkZ2VFcnJvchISCgR0eXBlGAEgASgJUgR0eXBlEhQKBWVycm9yGAIgASgJUgVlcnJvch'
    'IbCgZkZXRhaWwYAyABKAlIAFIGZGV0YWlsiAEBEiwKEXByb3RvY29sX3ZlcnNpb25zGAQgAygF'
    'UhFwcm90b2NvbF92ZXJzaW9ucxIeCgpyZXF1ZXN0X2lkGAUgASgJUgpyZXF1ZXN0X2lkQgkKB1'
    '9kZXRhaWw=');

@$core.Deprecated('Use statusSnapshotDescriptor instead')
const StatusSnapshot$json = {
  '1': 'StatusSnapshot',
  '2': [
    {'1': 'type', '3': 1, '4': 1, '5': 9, '10': 'type'},
    {
      '1': 'stat',
      '3': 2,
      '4': 1,
      '5': 11,
      '6': '.linuxcnc_ws.LinuxCncStat',
      '10': 'stat'
    },
    {
      '1': 'errors',
      '3': 3,
      '4': 3,
      '5': 11,
      '6': '.linuxcnc_ws.LinuxCncErrorMessage',
      '10': 'errors'
    },
    {
      '1': 'definition',
      '3': 4,
      '4': 1,
      '5': 11,
      '6': '.linuxcnc_ws.LinuxCncMachineDefinition',
      '9': 0,
      '10': 'definition',
      '17': true
    },
    {
      '1': 'tool_change',
      '3': 5,
      '4': 1,
      '5': 11,
      '6': '.linuxcnc_ws.ToolChangeRequest',
      '9': 1,
      '10': 'tool_change',
      '17': true
    },
    {
      '1': 'sampled_values',
      '3': 6,
      '4': 3,
      '5': 11,
      '6': '.linuxcnc_ws.StatusSnapshot.SampledValuesEntry',
      '10': 'sampled_values'
    },
    {'1': 'parameter_epoch', '3': 7, '4': 1, '5': 13, '10': 'parameter_epoch'},
  ],
  '3': [StatusSnapshot_SampledValuesEntry$json],
  '8': [
    {'1': '_definition'},
    {'1': '_tool_change'},
  ],
};

@$core.Deprecated('Use statusSnapshotDescriptor instead')
const StatusSnapshot_SampledValuesEntry$json = {
  '1': 'SampledValuesEntry',
  '2': [
    {'1': 'key', '3': 1, '4': 1, '5': 9, '10': 'key'},
    {'1': 'value', '3': 2, '4': 1, '5': 9, '10': 'value'},
  ],
  '7': {'7': true},
};

/// Descriptor for `StatusSnapshot`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List statusSnapshotDescriptor = $convert.base64Decode(
    'Cg5TdGF0dXNTbmFwc2hvdBISCgR0eXBlGAEgASgJUgR0eXBlEi0KBHN0YXQYAiABKAsyGS5saW'
    '51eGNuY193cy5MaW51eENuY1N0YXRSBHN0YXQSOQoGZXJyb3JzGAMgAygLMiEubGludXhjbmNf'
    'd3MuTGludXhDbmNFcnJvck1lc3NhZ2VSBmVycm9ycxJLCgpkZWZpbml0aW9uGAQgASgLMiYubG'
    'ludXhjbmNfd3MuTGludXhDbmNNYWNoaW5lRGVmaW5pdGlvbkgAUgpkZWZpbml0aW9uiAEBEkUK'
    'C3Rvb2xfY2hhbmdlGAUgASgLMh4ubGludXhjbmNfd3MuVG9vbENoYW5nZVJlcXVlc3RIAVILdG'
    '9vbF9jaGFuZ2WIAQESVgoOc2FtcGxlZF92YWx1ZXMYBiADKAsyLi5saW51eGNuY193cy5TdGF0'
    'dXNTbmFwc2hvdC5TYW1wbGVkVmFsdWVzRW50cnlSDnNhbXBsZWRfdmFsdWVzEigKD3BhcmFtZX'
    'Rlcl9lcG9jaBgHIAEoDVIPcGFyYW1ldGVyX2Vwb2NoGkAKElNhbXBsZWRWYWx1ZXNFbnRyeRIQ'
    'CgNrZXkYASABKAlSA2tleRIUCgV2YWx1ZRgCIAEoCVIFdmFsdWU6AjgBQg0KC19kZWZpbml0aW'
    '9uQg4KDF90b29sX2NoYW5nZQ==');

@$core.Deprecated('Use toolChangeRequestDescriptor instead')
const ToolChangeRequest$json = {
  '1': 'ToolChangeRequest',
  '2': [
    {'1': 'pending', '3': 1, '4': 1, '5': 8, '10': 'pending'},
    {'1': 'tool_number', '3': 2, '4': 1, '5': 5, '10': 'tool_number'},
  ],
};

/// Descriptor for `ToolChangeRequest`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List toolChangeRequestDescriptor = $convert.base64Decode(
    'ChFUb29sQ2hhbmdlUmVxdWVzdBIYCgdwZW5kaW5nGAEgASgIUgdwZW5kaW5nEiAKC3Rvb2xfbn'
    'VtYmVyGAIgASgFUgt0b29sX251bWJlcg==');

@$core.Deprecated('Use commandAckDescriptor instead')
const CommandAck$json = {
  '1': 'CommandAck',
  '2': [
    {'1': 'type', '3': 1, '4': 1, '5': 9, '10': 'type'},
    {'1': 'command', '3': 2, '4': 1, '5': 9, '10': 'command'},
    {'1': 'serial', '3': 3, '4': 1, '5': 5, '10': 'serial'},
    {'1': 'request_id', '3': 4, '4': 1, '5': 9, '10': 'request_id'},
    {'1': 'completed', '3': 5, '4': 1, '5': 8, '10': 'completed'},
  ],
};

/// Descriptor for `CommandAck`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List commandAckDescriptor = $convert.base64Decode(
    'CgpDb21tYW5kQWNrEhIKBHR5cGUYASABKAlSBHR5cGUSGAoHY29tbWFuZBgCIAEoCVIHY29tbW'
    'FuZBIWCgZzZXJpYWwYAyABKAVSBnNlcmlhbBIeCgpyZXF1ZXN0X2lkGAQgASgJUgpyZXF1ZXN0'
    'X2lkEhwKCWNvbXBsZXRlZBgFIAEoCFIJY29tcGxldGVk');

@$core.Deprecated('Use fileUploadResultDescriptor instead')
const FileUploadResult$json = {
  '1': 'FileUploadResult',
  '2': [
    {'1': 'type', '3': 1, '4': 1, '5': 9, '10': 'type'},
    {'1': 'path', '3': 2, '4': 1, '5': 9, '10': 'path'},
    {'1': 'sha256', '3': 3, '4': 1, '5': 9, '10': 'sha256'},
    {'1': 'size', '3': 4, '4': 1, '5': 3, '10': 'size'},
  ],
};

/// Descriptor for `FileUploadResult`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List fileUploadResultDescriptor = $convert.base64Decode(
    'ChBGaWxlVXBsb2FkUmVzdWx0EhIKBHR5cGUYASABKAlSBHR5cGUSEgoEcGF0aBgCIAEoCVIEcG'
    'F0aBIWCgZzaGEyNTYYAyABKAlSBnNoYTI1NhISCgRzaXplGAQgASgDUgRzaXpl');

@$core.Deprecated('Use fileListingDescriptor instead')
const FileListing$json = {
  '1': 'FileListing',
  '2': [
    {'1': 'type', '3': 1, '4': 1, '5': 9, '10': 'type'},
    {
      '1': 'entries',
      '3': 2,
      '4': 3,
      '5': 11,
      '6': '.linuxcnc_ws.FileEntry',
      '10': 'entries'
    },
    {'1': 'root', '3': 3, '4': 1, '5': 9, '10': 'root'},
  ],
};

/// Descriptor for `FileListing`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List fileListingDescriptor = $convert.base64Decode(
    'CgtGaWxlTGlzdGluZxISCgR0eXBlGAEgASgJUgR0eXBlEjAKB2VudHJpZXMYAiADKAsyFi5saW'
    '51eGNuY193cy5GaWxlRW50cnlSB2VudHJpZXMSEgoEcm9vdBgDIAEoCVIEcm9vdA==');

@$core.Deprecated('Use fileEntryDescriptor instead')
const FileEntry$json = {
  '1': 'FileEntry',
  '2': [
    {'1': 'path', '3': 1, '4': 1, '5': 9, '10': 'path'},
    {'1': 'size', '3': 2, '4': 1, '5': 3, '10': 'size'},
    {'1': 'is_directory', '3': 3, '4': 1, '5': 8, '10': 'is_directory'},
  ],
};

/// Descriptor for `FileEntry`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List fileEntryDescriptor = $convert.base64Decode(
    'CglGaWxlRW50cnkSEgoEcGF0aBgBIAEoCVIEcGF0aBISCgRzaXplGAIgASgDUgRzaXplEiIKDG'
    'lzX2RpcmVjdG9yeRgDIAEoCFIMaXNfZGlyZWN0b3J5');

@$core.Deprecated('Use validationResultDescriptor instead')
const ValidationResult$json = {
  '1': 'ValidationResult',
  '2': [
    {'1': 'type', '3': 1, '4': 1, '5': 9, '10': 'type'},
    {'1': 'ok', '3': 2, '4': 1, '5': 8, '10': 'ok'},
    {'1': 'error_text', '3': 3, '4': 1, '5': 9, '10': 'error_text'},
    {'1': 'line_text', '3': 4, '4': 1, '5': 9, '10': 'line_text'},
    {'1': 'line_number', '3': 5, '4': 1, '5': 5, '10': 'line_number'},
    {'1': 'request_id', '3': 6, '4': 1, '5': 9, '10': 'request_id'},
    {'1': 'sha256', '3': 7, '4': 1, '5': 9, '10': 'sha256'},
  ],
};

/// Descriptor for `ValidationResult`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List validationResultDescriptor = $convert.base64Decode(
    'ChBWYWxpZGF0aW9uUmVzdWx0EhIKBHR5cGUYASABKAlSBHR5cGUSDgoCb2sYAiABKAhSAm9rEh'
    '4KCmVycm9yX3RleHQYAyABKAlSCmVycm9yX3RleHQSHAoJbGluZV90ZXh0GAQgASgJUglsaW5l'
    'X3RleHQSIAoLbGluZV9udW1iZXIYBSABKAVSC2xpbmVfbnVtYmVyEh4KCnJlcXVlc3RfaWQYBi'
    'ABKAlSCnJlcXVlc3RfaWQSFgoGc2hhMjU2GAcgASgJUgZzaGEyNTY=');

@$core.Deprecated('Use halIntrospectReplyDescriptor instead')
const HalIntrospectReply$json = {
  '1': 'HalIntrospectReply',
  '2': [
    {'1': 'type', '3': 1, '4': 1, '5': 9, '10': 'type'},
    {
      '1': 'nodes',
      '3': 2,
      '4': 3,
      '5': 11,
      '6': '.linuxcnc_ws.HalNode',
      '10': 'nodes'
    },
  ],
};

/// Descriptor for `HalIntrospectReply`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List halIntrospectReplyDescriptor = $convert.base64Decode(
    'ChJIYWxJbnRyb3NwZWN0UmVwbHkSEgoEdHlwZRgBIAEoCVIEdHlwZRIqCgVub2RlcxgCIAMoCz'
    'IULmxpbnV4Y25jX3dzLkhhbE5vZGVSBW5vZGVz');

@$core.Deprecated('Use halNodeDescriptor instead')
const HalNode$json = {
  '1': 'HalNode',
  '2': [
    {'1': 'name', '3': 1, '4': 1, '5': 9, '10': 'name'},
    {'1': 'type', '3': 2, '4': 1, '5': 5, '10': 'type'},
    {
      '1': 'direction',
      '3': 3,
      '4': 1,
      '5': 5,
      '9': 0,
      '10': 'direction',
      '17': true
    },
    {'1': 'value', '3': 4, '4': 1, '5': 9, '10': 'value'},
    {'1': 'kind', '3': 5, '4': 1, '5': 9, '10': 'kind'},
  ],
  '8': [
    {'1': '_direction'},
  ],
};

/// Descriptor for `HalNode`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List halNodeDescriptor = $convert.base64Decode(
    'CgdIYWxOb2RlEhIKBG5hbWUYASABKAlSBG5hbWUSEgoEdHlwZRgCIAEoBVIEdHlwZRIhCglkaX'
    'JlY3Rpb24YAyABKAVIAFIJZGlyZWN0aW9uiAEBEhQKBXZhbHVlGAQgASgJUgV2YWx1ZRISCgRr'
    'aW5kGAUgASgJUgRraW5kQgwKCl9kaXJlY3Rpb24=');

@$core.Deprecated('Use parametersReplyDescriptor instead')
const ParametersReply$json = {
  '1': 'ParametersReply',
  '2': [
    {'1': 'type', '3': 1, '4': 1, '5': 9, '10': 'type'},
    {
      '1': 'work_offsets',
      '3': 2,
      '4': 3,
      '5': 11,
      '6': '.linuxcnc_ws.WorkOffsetParameters',
      '10': 'work_offsets'
    },
    {'1': 'g28', '3': 3, '4': 3, '5': 1, '10': 'g28'},
    {'1': 'g30', '3': 4, '4': 3, '5': 1, '10': 'g30'},
    {'1': 'linear_units', '3': 5, '4': 1, '5': 1, '10': 'linear_units'},
  ],
};

/// Descriptor for `ParametersReply`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List parametersReplyDescriptor = $convert.base64Decode(
    'Cg9QYXJhbWV0ZXJzUmVwbHkSEgoEdHlwZRgBIAEoCVIEdHlwZRJFCgx3b3JrX29mZnNldHMYAi'
    'ADKAsyIS5saW51eGNuY193cy5Xb3JrT2Zmc2V0UGFyYW1ldGVyc1IMd29ya19vZmZzZXRzEhAK'
    'A2cyOBgDIAMoAVIDZzI4EhAKA2czMBgEIAMoAVIDZzMwEiIKDGxpbmVhcl91bml0cxgFIAEoAV'
    'IMbGluZWFyX3VuaXRz');

@$core.Deprecated('Use workOffsetParametersDescriptor instead')
const WorkOffsetParameters$json = {
  '1': 'WorkOffsetParameters',
  '2': [
    {'1': 'offset', '3': 1, '4': 3, '5': 1, '10': 'offset'},
    {'1': 'rotation', '3': 2, '4': 1, '5': 1, '10': 'rotation'},
  ],
};

/// Descriptor for `WorkOffsetParameters`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List workOffsetParametersDescriptor = $convert.base64Decode(
    'ChRXb3JrT2Zmc2V0UGFyYW1ldGVycxIWCgZvZmZzZXQYASADKAFSBm9mZnNldBIaCghyb3RhdG'
    'lvbhgCIAEoAVIIcm90YXRpb24=');

@$core.Deprecated('Use selectVersionDescriptor instead')
const SelectVersion$json = {
  '1': 'SelectVersion',
  '2': [
    {'1': 'type', '3': 1, '4': 1, '5': 9, '10': 'type'},
    {'1': 'protocol_version', '3': 2, '4': 1, '5': 5, '10': 'protocol_version'},
  ],
};

/// Descriptor for `SelectVersion`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List selectVersionDescriptor = $convert.base64Decode(
    'Cg1TZWxlY3RWZXJzaW9uEhIKBHR5cGUYASABKAlSBHR5cGUSKgoQcHJvdG9jb2xfdmVyc2lvbh'
    'gCIAEoBVIQcHJvdG9jb2xfdmVyc2lvbg==');

@$core.Deprecated('Use statusRequestDescriptor instead')
const StatusRequest$json = {
  '1': 'StatusRequest',
  '2': [
    {'1': 'type', '3': 1, '4': 1, '5': 9, '10': 'type'},
    {'1': 'pinned_names', '3': 2, '4': 3, '5': 9, '10': 'pinned_names'},
  ],
};

/// Descriptor for `StatusRequest`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List statusRequestDescriptor = $convert.base64Decode(
    'Cg1TdGF0dXNSZXF1ZXN0EhIKBHR5cGUYASABKAlSBHR5cGUSIgoMcGlubmVkX25hbWVzGAIgAy'
    'gJUgxwaW5uZWRfbmFtZXM=');

@$core.Deprecated('Use commandRequestDescriptor instead')
const CommandRequest$json = {
  '1': 'CommandRequest',
  '2': [
    {'1': 'type', '3': 1, '4': 1, '5': 9, '10': 'type'},
    {'1': 'name', '3': 2, '4': 1, '5': 9, '10': 'name'},
    {
      '1': 'args',
      '3': 3,
      '4': 1,
      '5': 11,
      '6': '.google.protobuf.Struct',
      '10': 'args'
    },
    {'1': 'request_id', '3': 4, '4': 1, '5': 9, '10': 'request_id'},
  ],
};

/// Descriptor for `CommandRequest`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List commandRequestDescriptor = $convert.base64Decode(
    'Cg5Db21tYW5kUmVxdWVzdBISCgR0eXBlGAEgASgJUgR0eXBlEhIKBG5hbWUYAiABKAlSBG5hbW'
    'USKwoEYXJncxgDIAEoCzIXLmdvb2dsZS5wcm90b2J1Zi5TdHJ1Y3RSBGFyZ3MSHgoKcmVxdWVz'
    'dF9pZBgEIAEoCVIKcmVxdWVzdF9pZA==');

@$core.Deprecated('Use halIntrospectRequestDescriptor instead')
const HalIntrospectRequest$json = {
  '1': 'HalIntrospectRequest',
  '2': [
    {'1': 'type', '3': 1, '4': 1, '5': 9, '10': 'type'},
  ],
};

/// Descriptor for `HalIntrospectRequest`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List halIntrospectRequestDescriptor = $convert
    .base64Decode('ChRIYWxJbnRyb3NwZWN0UmVxdWVzdBISCgR0eXBlGAEgASgJUgR0eXBl');

@$core.Deprecated('Use parametersRequestDescriptor instead')
const ParametersRequest$json = {
  '1': 'ParametersRequest',
  '2': [
    {'1': 'type', '3': 1, '4': 1, '5': 9, '10': 'type'},
  ],
};

/// Descriptor for `ParametersRequest`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List parametersRequestDescriptor = $convert
    .base64Decode('ChFQYXJhbWV0ZXJzUmVxdWVzdBISCgR0eXBlGAEgASgJUgR0eXBl');

@$core.Deprecated('Use validateRequestDescriptor instead')
const ValidateRequest$json = {
  '1': 'ValidateRequest',
  '2': [
    {'1': 'type', '3': 1, '4': 1, '5': 9, '10': 'type'},
    {'1': 'path', '3': 2, '4': 1, '5': 9, '10': 'path'},
    {'1': 'request_id', '3': 3, '4': 1, '5': 9, '10': 'request_id'},
  ],
};

/// Descriptor for `ValidateRequest`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List validateRequestDescriptor = $convert.base64Decode(
    'Cg9WYWxpZGF0ZVJlcXVlc3QSEgoEdHlwZRgBIAEoCVIEdHlwZRISCgRwYXRoGAIgASgJUgRwYX'
    'RoEh4KCnJlcXVlc3RfaWQYAyABKAlSCnJlcXVlc3RfaWQ=');

@$core.Deprecated('Use linuxCncMachineDefinitionDescriptor instead')
const LinuxCncMachineDefinition$json = {
  '1': 'LinuxCncMachineDefinition',
  '2': [
    {
      '1': 'axis_max_velocity',
      '3': 1,
      '4': 3,
      '5': 1,
      '10': 'axis_max_velocity'
    },
    {
      '1': 'traj_max_velocity',
      '3': 2,
      '4': 1,
      '5': 1,
      '9': 0,
      '10': 'traj_max_velocity',
      '17': true
    },
  ],
  '8': [
    {'1': '_traj_max_velocity'},
  ],
};

/// Descriptor for `LinuxCncMachineDefinition`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List linuxCncMachineDefinitionDescriptor = $convert.base64Decode(
    'ChlMaW51eENuY01hY2hpbmVEZWZpbml0aW9uEiwKEWF4aXNfbWF4X3ZlbG9jaXR5GAEgAygBUh'
    'FheGlzX21heF92ZWxvY2l0eRIxChF0cmFqX21heF92ZWxvY2l0eRgCIAEoAUgAUhF0cmFqX21h'
    'eF92ZWxvY2l0eYgBAUIUChJfdHJhal9tYXhfdmVsb2NpdHk=');

@$core.Deprecated('Use linuxCncStatDescriptor instead')
const LinuxCncStat$json = {
  '1': 'LinuxCncStat',
  '2': [
    {'1': 'actual_position', '3': 1, '4': 3, '5': 1, '10': 'actual_position'},
    {'1': 'position', '3': 2, '4': 3, '5': 1, '10': 'position'},
    {'1': 'g5x_offset', '3': 3, '4': 3, '5': 1, '10': 'g5x_offset'},
    {'1': 'g5x_index', '3': 4, '4': 1, '5': 5, '10': 'g5x_index'},
    {'1': 'g92_offset', '3': 5, '4': 3, '5': 1, '10': 'g92_offset'},
    {'1': 'tool_offset', '3': 6, '4': 3, '5': 1, '10': 'tool_offset'},
    {'1': 'task_state', '3': 7, '4': 1, '5': 5, '10': 'task_state'},
    {'1': 'task_mode', '3': 8, '4': 1, '5': 5, '10': 'task_mode'},
    {'1': 'interp_state', '3': 9, '4': 1, '5': 5, '10': 'interp_state'},
    {'1': 'exec_state', '3': 10, '4': 1, '5': 5, '10': 'exec_state'},
    {'1': 'motion_mode', '3': 11, '4': 1, '5': 5, '10': 'motion_mode'},
    {'1': 'state', '3': 12, '4': 1, '5': 5, '10': 'state'},
    {'1': 'estop', '3': 13, '4': 1, '5': 5, '10': 'estop'},
    {'1': 'enabled', '3': 14, '4': 1, '5': 5, '10': 'enabled'},
    {'1': 'paused', '3': 15, '4': 1, '5': 5, '10': 'paused'},
    {'1': 'homed', '3': 16, '4': 3, '5': 5, '10': 'homed'},
    {'1': 'limit', '3': 17, '4': 3, '5': 5, '10': 'limit'},
    {'1': 'axis_mask', '3': 18, '4': 1, '5': 5, '10': 'axis_mask'},
    {'1': 'joints', '3': 19, '4': 1, '5': 5, '10': 'joints'},
    {'1': 'spindles', '3': 20, '4': 1, '5': 5, '10': 'spindles'},
    {
      '1': 'axis',
      '3': 21,
      '4': 3,
      '5': 11,
      '6': '.linuxcnc_ws.LinuxCncAxisStat',
      '10': 'axis'
    },
    {
      '1': 'joint',
      '3': 22,
      '4': 3,
      '5': 11,
      '6': '.linuxcnc_ws.LinuxCncJointStat',
      '10': 'joint'
    },
    {
      '1': 'spindle',
      '3': 23,
      '4': 3,
      '5': 11,
      '6': '.linuxcnc_ws.LinuxCncSpindleStat',
      '10': 'spindle'
    },
    {'1': 'feedrate', '3': 24, '4': 1, '5': 1, '10': 'feedrate'},
    {'1': 'rapidrate', '3': 25, '4': 1, '5': 1, '10': 'rapidrate'},
    {'1': 'current_line', '3': 26, '4': 1, '5': 5, '10': 'current_line'},
    {'1': 'motion_line', '3': 27, '4': 1, '5': 5, '10': 'motion_line'},
    {'1': 'file', '3': 28, '4': 1, '5': 9, '10': 'file'},
    {
      '1': 'echo_serial_number',
      '3': 29,
      '4': 1,
      '5': 5,
      '10': 'echo_serial_number'
    },
    {'1': 'linear_units', '3': 30, '4': 1, '5': 1, '10': 'linear_units'},
    {'1': 'angular_units', '3': 31, '4': 1, '5': 1, '10': 'angular_units'},
    {'1': 'ini_filename', '3': 32, '4': 1, '5': 9, '10': 'ini_filename'},
    {'1': 'read_line', '3': 33, '4': 1, '5': 5, '10': 'read_line'},
    {'1': 'queue', '3': 34, '4': 1, '5': 5, '10': 'queue'},
    {'1': 'queue_full', '3': 35, '4': 1, '5': 8, '10': 'queue_full'},
    {'1': 'flood', '3': 36, '4': 1, '5': 5, '10': 'flood'},
    {'1': 'mist', '3': 37, '4': 1, '5': 5, '10': 'mist'},
    {'1': 'current_vel', '3': 38, '4': 1, '5': 1, '10': 'current_vel'},
    {'1': 'optional_stop', '3': 39, '4': 1, '5': 8, '10': 'optional_stop'},
    {'1': 'gcodes', '3': 40, '4': 3, '5': 5, '10': 'gcodes'},
    {'1': 'mcodes', '3': 41, '4': 3, '5': 5, '10': 'mcodes'},
    {'1': 'settings', '3': 42, '4': 3, '5': 1, '10': 'settings'},
  ],
};

/// Descriptor for `LinuxCncStat`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List linuxCncStatDescriptor = $convert.base64Decode(
    'CgxMaW51eENuY1N0YXQSKAoPYWN0dWFsX3Bvc2l0aW9uGAEgAygBUg9hY3R1YWxfcG9zaXRpb2'
    '4SGgoIcG9zaXRpb24YAiADKAFSCHBvc2l0aW9uEh4KCmc1eF9vZmZzZXQYAyADKAFSCmc1eF9v'
    'ZmZzZXQSHAoJZzV4X2luZGV4GAQgASgFUglnNXhfaW5kZXgSHgoKZzkyX29mZnNldBgFIAMoAV'
    'IKZzkyX29mZnNldBIgCgt0b29sX29mZnNldBgGIAMoAVILdG9vbF9vZmZzZXQSHgoKdGFza19z'
    'dGF0ZRgHIAEoBVIKdGFza19zdGF0ZRIcCgl0YXNrX21vZGUYCCABKAVSCXRhc2tfbW9kZRIiCg'
    'xpbnRlcnBfc3RhdGUYCSABKAVSDGludGVycF9zdGF0ZRIeCgpleGVjX3N0YXRlGAogASgFUgpl'
    'eGVjX3N0YXRlEiAKC21vdGlvbl9tb2RlGAsgASgFUgttb3Rpb25fbW9kZRIUCgVzdGF0ZRgMIA'
    'EoBVIFc3RhdGUSFAoFZXN0b3AYDSABKAVSBWVzdG9wEhgKB2VuYWJsZWQYDiABKAVSB2VuYWJs'
    'ZWQSFgoGcGF1c2VkGA8gASgFUgZwYXVzZWQSFAoFaG9tZWQYECADKAVSBWhvbWVkEhQKBWxpbW'
    'l0GBEgAygFUgVsaW1pdBIcCglheGlzX21hc2sYEiABKAVSCWF4aXNfbWFzaxIWCgZqb2ludHMY'
    'EyABKAVSBmpvaW50cxIaCghzcGluZGxlcxgUIAEoBVIIc3BpbmRsZXMSMQoEYXhpcxgVIAMoCz'
    'IdLmxpbnV4Y25jX3dzLkxpbnV4Q25jQXhpc1N0YXRSBGF4aXMSNAoFam9pbnQYFiADKAsyHi5s'
    'aW51eGNuY193cy5MaW51eENuY0pvaW50U3RhdFIFam9pbnQSOgoHc3BpbmRsZRgXIAMoCzIgLm'
    'xpbnV4Y25jX3dzLkxpbnV4Q25jU3BpbmRsZVN0YXRSB3NwaW5kbGUSGgoIZmVlZHJhdGUYGCAB'
    'KAFSCGZlZWRyYXRlEhwKCXJhcGlkcmF0ZRgZIAEoAVIJcmFwaWRyYXRlEiIKDGN1cnJlbnRfbG'
    'luZRgaIAEoBVIMY3VycmVudF9saW5lEiAKC21vdGlvbl9saW5lGBsgASgFUgttb3Rpb25fbGlu'
    'ZRISCgRmaWxlGBwgASgJUgRmaWxlEi4KEmVjaG9fc2VyaWFsX251bWJlchgdIAEoBVISZWNob1'
    '9zZXJpYWxfbnVtYmVyEiIKDGxpbmVhcl91bml0cxgeIAEoAVIMbGluZWFyX3VuaXRzEiQKDWFu'
    'Z3VsYXJfdW5pdHMYHyABKAFSDWFuZ3VsYXJfdW5pdHMSIgoMaW5pX2ZpbGVuYW1lGCAgASgJUg'
    'xpbmlfZmlsZW5hbWUSHAoJcmVhZF9saW5lGCEgASgFUglyZWFkX2xpbmUSFAoFcXVldWUYIiAB'
    'KAVSBXF1ZXVlEh4KCnF1ZXVlX2Z1bGwYIyABKAhSCnF1ZXVlX2Z1bGwSFAoFZmxvb2QYJCABKA'
    'VSBWZsb29kEhIKBG1pc3QYJSABKAVSBG1pc3QSIAoLY3VycmVudF92ZWwYJiABKAFSC2N1cnJl'
    'bnRfdmVsEiQKDW9wdGlvbmFsX3N0b3AYJyABKAhSDW9wdGlvbmFsX3N0b3ASFgoGZ2NvZGVzGC'
    'ggAygFUgZnY29kZXMSFgoGbWNvZGVzGCkgAygFUgZtY29kZXMSGgoIc2V0dGluZ3MYKiADKAFS'
    'CHNldHRpbmdz');

@$core.Deprecated('Use linuxCncAxisStatDescriptor instead')
const LinuxCncAxisStat$json = {
  '1': 'LinuxCncAxisStat',
  '2': [
    {
      '1': 'min_position_limit',
      '3': 1,
      '4': 1,
      '5': 1,
      '10': 'min_position_limit'
    },
    {
      '1': 'max_position_limit',
      '3': 2,
      '4': 1,
      '5': 1,
      '10': 'max_position_limit'
    },
    {'1': 'velocity', '3': 3, '4': 1, '5': 1, '10': 'velocity'},
  ],
};

/// Descriptor for `LinuxCncAxisStat`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List linuxCncAxisStatDescriptor = $convert.base64Decode(
    'ChBMaW51eENuY0F4aXNTdGF0Ei4KEm1pbl9wb3NpdGlvbl9saW1pdBgBIAEoAVISbWluX3Bvc2'
    'l0aW9uX2xpbWl0Ei4KEm1heF9wb3NpdGlvbl9saW1pdBgCIAEoAVISbWF4X3Bvc2l0aW9uX2xp'
    'bWl0EhoKCHZlbG9jaXR5GAMgASgBUgh2ZWxvY2l0eQ==');

@$core.Deprecated('Use linuxCncJointStatDescriptor instead')
const LinuxCncJointStat$json = {
  '1': 'LinuxCncJointStat',
  '2': [
    {'1': 'homed', '3': 1, '4': 1, '5': 5, '10': 'homed'},
    {'1': 'homing', '3': 2, '4': 1, '5': 5, '10': 'homing'},
    {'1': 'inpos', '3': 3, '4': 1, '5': 5, '10': 'inpos'},
    {'1': 'enabled', '3': 4, '4': 1, '5': 5, '10': 'enabled'},
    {'1': 'fault', '3': 5, '4': 1, '5': 5, '10': 'fault'},
    {'1': 'joint_type', '3': 6, '4': 1, '5': 5, '10': 'jointType'},
    {'1': 'units', '3': 7, '4': 1, '5': 1, '10': 'units'},
    {'1': 'velocity', '3': 8, '4': 1, '5': 1, '10': 'velocity'},
    {
      '1': 'min_position_limit',
      '3': 9,
      '4': 1,
      '5': 1,
      '10': 'min_position_limit'
    },
    {
      '1': 'max_position_limit',
      '3': 10,
      '4': 1,
      '5': 1,
      '10': 'max_position_limit'
    },
    {'1': 'min_hard_limit', '3': 11, '4': 1, '5': 5, '10': 'min_hard_limit'},
    {'1': 'max_hard_limit', '3': 12, '4': 1, '5': 5, '10': 'max_hard_limit'},
    {'1': 'min_soft_limit', '3': 13, '4': 1, '5': 5, '10': 'min_soft_limit'},
    {'1': 'max_soft_limit', '3': 14, '4': 1, '5': 5, '10': 'max_soft_limit'},
    {'1': 'override_limits', '3': 15, '4': 1, '5': 5, '10': 'override_limits'},
  ],
};

/// Descriptor for `LinuxCncJointStat`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List linuxCncJointStatDescriptor = $convert.base64Decode(
    'ChFMaW51eENuY0pvaW50U3RhdBIUCgVob21lZBgBIAEoBVIFaG9tZWQSFgoGaG9taW5nGAIgAS'
    'gFUgZob21pbmcSFAoFaW5wb3MYAyABKAVSBWlucG9zEhgKB2VuYWJsZWQYBCABKAVSB2VuYWJs'
    'ZWQSFAoFZmF1bHQYBSABKAVSBWZhdWx0Eh0KCmpvaW50X3R5cGUYBiABKAVSCWpvaW50VHlwZR'
    'IUCgV1bml0cxgHIAEoAVIFdW5pdHMSGgoIdmVsb2NpdHkYCCABKAFSCHZlbG9jaXR5Ei4KEm1p'
    'bl9wb3NpdGlvbl9saW1pdBgJIAEoAVISbWluX3Bvc2l0aW9uX2xpbWl0Ei4KEm1heF9wb3NpdG'
    'lvbl9saW1pdBgKIAEoAVISbWF4X3Bvc2l0aW9uX2xpbWl0EiYKDm1pbl9oYXJkX2xpbWl0GAsg'
    'ASgFUg5taW5faGFyZF9saW1pdBImCg5tYXhfaGFyZF9saW1pdBgMIAEoBVIObWF4X2hhcmRfbG'
    'ltaXQSJgoObWluX3NvZnRfbGltaXQYDSABKAVSDm1pbl9zb2Z0X2xpbWl0EiYKDm1heF9zb2Z0'
    'X2xpbWl0GA4gASgFUg5tYXhfc29mdF9saW1pdBIoCg9vdmVycmlkZV9saW1pdHMYDyABKAVSD2'
    '92ZXJyaWRlX2xpbWl0cw==');

@$core.Deprecated('Use linuxCncSpindleStatDescriptor instead')
const LinuxCncSpindleStat$json = {
  '1': 'LinuxCncSpindleStat',
  '2': [
    {'1': 'speed', '3': 1, '4': 1, '5': 1, '10': 'speed'},
    {'1': 'direction', '3': 2, '4': 1, '5': 5, '10': 'direction'},
    {'1': 'enabled', '3': 3, '4': 1, '5': 5, '10': 'enabled'},
    {'1': 'brake', '3': 4, '4': 1, '5': 5, '10': 'brake'},
    {'1': 'override', '3': 5, '4': 1, '5': 1, '10': 'override'},
    {'1': 'override_enabled', '3': 6, '4': 1, '5': 5, '10': 'override_enabled'},
    {'1': 'orient_fault', '3': 8, '4': 1, '5': 5, '10': 'orient_fault'},
    {'1': 'orient_state', '3': 9, '4': 1, '5': 5, '10': 'orient_state'},
  ],
  '9': [
    {'1': 7, '2': 8},
  ],
  '10': ['increasing'],
};

/// Descriptor for `LinuxCncSpindleStat`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List linuxCncSpindleStatDescriptor = $convert.base64Decode(
    'ChNMaW51eENuY1NwaW5kbGVTdGF0EhQKBXNwZWVkGAEgASgBUgVzcGVlZBIcCglkaXJlY3Rpb2'
    '4YAiABKAVSCWRpcmVjdGlvbhIYCgdlbmFibGVkGAMgASgFUgdlbmFibGVkEhQKBWJyYWtlGAQg'
    'ASgFUgVicmFrZRIaCghvdmVycmlkZRgFIAEoAVIIb3ZlcnJpZGUSKgoQb3ZlcnJpZGVfZW5hYm'
    'xlZBgGIAEoBVIQb3ZlcnJpZGVfZW5hYmxlZBIiCgxvcmllbnRfZmF1bHQYCCABKAVSDG9yaWVu'
    'dF9mYXVsdBIiCgxvcmllbnRfc3RhdGUYCSABKAVSDG9yaWVudF9zdGF0ZUoECAcQCFIKaW5jcm'
    'Vhc2luZw==');

@$core.Deprecated('Use linuxCncErrorMessageDescriptor instead')
const LinuxCncErrorMessage$json = {
  '1': 'LinuxCncErrorMessage',
  '2': [
    {'1': 'kind', '3': 1, '4': 1, '5': 5, '10': 'kind'},
    {'1': 'text', '3': 2, '4': 1, '5': 9, '10': 'text'},
  ],
};

/// Descriptor for `LinuxCncErrorMessage`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List linuxCncErrorMessageDescriptor = $convert.base64Decode(
    'ChRMaW51eENuY0Vycm9yTWVzc2FnZRISCgRraW5kGAEgASgFUgRraW5kEhIKBHRleHQYAiABKA'
    'lSBHRleHQ=');
