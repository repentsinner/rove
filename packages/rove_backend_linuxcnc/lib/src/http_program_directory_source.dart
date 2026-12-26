import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:crypto/crypto.dart';
import 'package:linuxcnc_protocol/linuxcnc_protocol.dart' as lcnc;

import 'data_plane_uri.dart';

/// One HTTP GET: the target URL in, the status code, headers, and raw body
/// bytes out. Abstracts the transport so listing/fetch logic (URL
/// derivation, ProtoJSON parsing, checksum verification) is testable without
/// a live socket. Sibling of [HttpPut] (the upload data-plane).
typedef HttpGet = Future<HttpGetResponse> Function(Uri url);

/// The outcome of an HTTP GET — status code, lower-cased response headers,
/// and raw body bytes (the exact stored bytes a fetch checks byte-for-byte).
class HttpGetResponse {
  final int statusCode;
  final Map<String, String> headers;
  final List<int> body;

  const HttpGetResponse({
    required this.statusCode,
    required this.headers,
    required this.body,
  });
}

/// LinuxCNC program directory source over the bridge's HTTP `GET` data-plane
/// (§spec:program-library, §spec:linuxcnc-program-execution).
///
/// The base address is derived from the active control connection: the
/// `ws://host:port` (or `wss://`) URL becomes `http://host:port` (or
/// `https://`), the same derivation the upload client uses — one seam, one
/// port (§spec:wire-protocol). [list] GETs `/files` and parses the
/// [lcnc.FileListing] ProtoJSON; [fetch] GETs `/files/{path}`, reads the raw
/// bytes and the `X-Rove-Sha256` header, and verifies the checksum before
/// building a [GCodeFile] — the fetched-equals-stored proof.
class HttpProgramDirectorySource implements ProgramDirectorySource {
  static const _checksumHeader = 'x-rove-sha256';

  final CommunicationRepository _communicationRepository;
  final HttpGet _httpGet;

  HttpProgramDirectorySource({
    required CommunicationRepository communicationRepository,
    required HttpGet httpGet,
  }) : _communicationRepository = communicationRepository,
       _httpGet = httpGet;

  @override
  Future<ProgramDirectoryListing> list() async {
    final base = await _base();
    final target = base.replace(pathSegments: ['files']);

    final HttpGetResponse response;
    try {
      response = await _httpGet(target);
    } on Object catch (error) {
      throw ProgramDirectoryException('listing transport failed: $error');
    }
    if (response.statusCode != 200) {
      throw ProgramDirectoryException(
        'controller rejected the listing (HTTP ${response.statusCode})',
      );
    }

    final listing = _parseListing(utf8.decode(response.body));
    final entries = listing.entries
        .map((e) => ProgramDirectoryEntry(path: e.path, size: e.size.toInt()))
        .toList();
    // The bridge reads the live program directory; a non-null root labels the
    // remote folder, distinguishing it from an unset local folder. The root is
    // the controller's `PROGRAM_PREFIX` (reported by the bridge); the Explorer
    // labels itself with its basename. The directory is controller-owned, so it
    // is not operator-settable from the Explorer (§spec:program-library).
    return ProgramDirectoryListing(
      root: listing.root,
      entries: entries,
      operatorSettable: false,
    );
  }

  @override
  Future<GCodeFile> fetch(ProgramDirectoryEntry entry) async {
    final base = await _base();
    final target = base.replace(
      pathSegments: ['files', ...entry.path.split('/')],
    );

    final HttpGetResponse response;
    try {
      response = await _httpGet(target);
    } on Object catch (error) {
      throw ProgramDirectoryException('fetch transport failed: $error');
    }
    if (response.statusCode != 200) {
      throw ProgramDirectoryException(
        'controller rejected the fetch (HTTP ${response.statusCode}): '
        '${entry.path}',
      );
    }

    // The checksum is the fetched-equals-stored proof (§spec:program-library,
    // §spec:linuxcnc-program-execution): the bridge always sets the header, so
    // an absent header is itself an integrity failure — never accept the bytes
    // unverified.
    final reported = response.headers[_checksumHeader];
    final localDigest = sha256.convert(response.body).toString();
    if (reported == null) {
      throw ProgramDirectoryException(
        'fetch of ${entry.path} carried no $_checksumHeader checksum: '
        'cannot verify fetched-equals-stored',
      );
    }
    if (reported != localDigest) {
      throw ProgramDirectoryException(
        'fetch checksum mismatch for ${entry.path}: controller reported '
        '$reported, local is $localDigest',
      );
    }

    return GCodeFile.fromContent(
      filename: entry.filename,
      content: decodeProgramText(response.body, entry.path),
      path: entry.path,
      checksum: localDigest,
    );
  }

  /// Derive the HTTP data-plane base URI from the control-plane URL: swap the
  /// WebSocket scheme for its HTTP sibling, keep host and port.
  Future<Uri> _base() async {
    final controlUrl = await _communicationRepository.getConnectionUrl();
    if (controlUrl == null) {
      throw const ProgramDirectoryException(
        'no active connection: cannot resolve the program data-plane',
      );
    }
    return dataPlaneBase(controlUrl);
  }

  static lcnc.FileListing _parseListing(String body) {
    final Object? decoded;
    try {
      decoded = jsonDecode(body);
    } on FormatException catch (error) {
      throw ProgramDirectoryException('malformed file listing: $error');
    }
    try {
      return lcnc.FileListing()
        ..mergeFromProto3Json(decoded, ignoreUnknownFields: true);
    } on FormatException catch (error) {
      throw ProgramDirectoryException('unparseable file listing: $error');
    }
  }
}

/// Production [HttpGet] over `dart:io` `HttpClient` — one request per call,
/// returning status, lower-cased headers, and raw body bytes. Used by DI;
/// tests inject a scripted [HttpGet] instead. Sibling of `ioHttpPut`.
Future<HttpGetResponse> ioHttpGet(Uri url) async {
  final client = HttpClient();
  try {
    final request = await client.getUrl(url);
    final response = await request.close();
    final builder = BytesBuilder(copy: false);
    await for (final chunk in response) {
      builder.add(chunk);
    }
    final headers = <String, String>{};
    response.headers.forEach((name, values) {
      headers[name.toLowerCase()] = values.join(',');
    });
    return HttpGetResponse(
      statusCode: response.statusCode,
      headers: headers,
      body: builder.takeBytes(),
    );
  } finally {
    client.close(force: true);
  }
}
