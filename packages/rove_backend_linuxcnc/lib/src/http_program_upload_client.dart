import 'dart:convert';
import 'dart:io';

import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:crypto/crypto.dart';
import 'package:linuxcnc_protocol/linuxcnc_protocol.dart' as lcnc;

import 'data_plane_uri.dart';

/// One HTTP PUT: the bytes and the target URL in, the status code and the
/// response body out. Abstracts the transport so the upload logic
/// (URL derivation, checksum verification, ProtoJSON parsing) is testable
/// without a live socket.
typedef HttpPut = Future<HttpPutResponse> Function(Uri url, List<int> body);

/// The outcome of an HTTP PUT — status code and decoded text body.
class HttpPutResponse {
  final int statusCode;
  final String body;

  const HttpPutResponse({required this.statusCode, required this.body});
}

/// Uploads programs to the bridge's HTTP `PUT /files/{name}` data-plane
/// (§spec:linuxcnc-program-execution), the sibling of the WebSocket control channel on the **same
/// port** (§spec:wire-protocol).
///
/// The base address is derived from the active control connection: the
/// `ws://host:port` (or `wss://`) URL becomes `http://host:port` (or
/// `https://`), so the data-plane needs no separate discovery — one seam,
/// one port (§spec:linuxcnc-program-execution). The PUT response body is the ProtoJSON
/// [lcnc.FileUploadResult]; this client verifies the returned checksum
/// against the bytes it sent before reporting success — the upload-to-
/// render sync proof (§spec:linuxcnc-program-execution).
class HttpProgramUploadClient implements ProgramUploadClient {
  final CommunicationRepository _communicationRepository;
  final HttpPut _httpPut;

  HttpProgramUploadClient({
    required CommunicationRepository communicationRepository,
    required HttpPut httpPut,
  }) : _communicationRepository = communicationRepository,
       _httpPut = httpPut;

  @override
  Future<UploadedProgram> upload(String name, List<int> bytes) async {
    final controlUrl = await _communicationRepository.getConnectionUrl();
    if (controlUrl == null) {
      throw const ProgramUploadException(
        'no active connection: cannot resolve the upload data-plane',
      );
    }
    final target = _uploadUri(controlUrl, name);

    final HttpPutResponse response;
    try {
      response = await _httpPut(target, bytes);
    } on Object catch (error) {
      throw ProgramUploadException('upload transport failed: $error');
    }

    if (response.statusCode != 200) {
      throw ProgramUploadException(
        'controller rejected the upload (HTTP ${response.statusCode}): '
        '${response.body}',
      );
    }

    final result = _parseResult(response.body);
    final localDigest = sha256.convert(bytes).toString();
    if (result.sha256 != localDigest) {
      throw ProgramUploadException(
        'upload checksum mismatch: controller reported ${result.sha256}, '
        'local is $localDigest',
      );
    }

    return UploadedProgram(
      controllerPath: result.path,
      sha256: result.sha256,
      size: result.size.toInt(),
    );
  }

  /// Derive the data-plane upload URI from the control-plane URL: swap the
  /// WebSocket scheme for its HTTP sibling, keep host and port, and route
  /// to `/files/{name}` (§spec:linuxcnc-program-execution). The name is path-segment-encoded so a
  /// space or unusual character cannot break the route.
  static Uri _uploadUri(String controlUrl, String name) {
    return dataPlaneBase(controlUrl).replace(pathSegments: ['files', name]);
  }

  static lcnc.FileUploadResult _parseResult(String body) {
    final Object? decoded;
    try {
      decoded = jsonDecode(body);
    } on FormatException catch (error) {
      throw ProgramUploadException('malformed upload result: $error');
    }
    try {
      return lcnc.FileUploadResult()
        ..mergeFromProto3Json(decoded, ignoreUnknownFields: true);
    } on FormatException catch (error) {
      throw ProgramUploadException('unparseable upload result: $error');
    }
  }
}

/// Production [HttpPut] over `dart:io` `HttpClient` — one request per
/// upload, the program bytes as an octet-stream body. Used by DI; tests
/// inject a scripted [HttpPut] instead.
Future<HttpPutResponse> ioHttpPut(Uri url, List<int> body) async {
  final client = HttpClient();
  try {
    final request = await client.putUrl(url);
    request.headers.contentType = ContentType.binary;
    request.add(body);
    final response = await request.close();
    final text = await response.transform(utf8.decoder).join();
    return HttpPutResponse(statusCode: response.statusCode, body: text);
  } finally {
    client.close(force: true);
  }
}
