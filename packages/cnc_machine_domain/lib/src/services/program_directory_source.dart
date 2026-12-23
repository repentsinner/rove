import 'dart:convert';

import '../entities/gcode_file.dart';

/// Lists and reads the active controller's program directory
/// (§spec:program-library).
///
/// Backend-neutral by intent (§spec:backend-seam): the Explorer browses one
/// program directory regardless of controller. grblHAL owns no remote
/// filesystem, so its source reads the active profile's local
/// `programDirectory`; LinuxCNC's interpreter reads from the controller's
/// own filesystem, reachable only across the bridge, so its source lists and
/// fetches over the bridge HTTP data-plane (§spec:linuxcnc-program-execution).
///
/// The implementation lives in infrastructure (local `dart:io` walk or the
/// bridge's HTTP `GET` data-plane); this interface keeps the Explorer and
/// the file-management bloc free of transport and backend detail.
abstract class ProgramDirectorySource {
  /// List the current backend's program directory.
  ///
  /// Returns a [ProgramDirectoryListing] whose entries are the program
  /// files under the directory root. When the grblHAL active profile has no
  /// `programDirectory` set, the listing is *unset* (null root, empty
  /// entries) — distinct from an *empty* set folder (non-null root, empty
  /// entries). The Explorer surfaces the unset case as its Open-Folder
  /// placeholder.
  ///
  /// Throws [ProgramDirectoryException] when the directory cannot be read or
  /// the transport fails.
  Future<ProgramDirectoryListing> list();

  /// Resolve [entry]'s bytes into a renderable [GCodeFile].
  ///
  /// grbl reads the local file; LinuxCNC fetches over the bridge and
  /// verifies the returned SHA-256 against the bytes (the fetched-equals-
  /// stored proof, §spec:linuxcnc-program-execution).
  ///
  /// Throws [ProgramDirectoryException] when the bytes cannot be read or the
  /// checksum does not match.
  Future<GCodeFile> fetch(ProgramDirectoryEntry entry);
}

/// One file in a [ProgramDirectoryListing] (§spec:program-library).
///
/// Backend-neutral domain type mirroring the bridge's wire `FileEntry`; the
/// generated proto type stays below the infrastructure boundary.
class ProgramDirectoryEntry {
  /// Path relative to the directory root, `/`-separated
  /// (e.g. "rove/job.ngc"). For the bridge source this is the value passed
  /// to `GET /files/{path}`; for the local source it is the path relative
  /// to the profile's `programDirectory`.
  final String path;

  /// File size in bytes.
  final int size;

  const ProgramDirectoryEntry({required this.path, required this.size});

  /// The file's name: the last `/`-separated segment of [path].
  String get filename {
    final slash = path.lastIndexOf('/');
    return slash == -1 ? path : path.substring(slash + 1);
  }

  @override
  bool operator ==(Object other) =>
      other is ProgramDirectoryEntry &&
      other.path == path &&
      other.size == size;

  @override
  int get hashCode => Object.hash(path, size);

  @override
  String toString() => 'ProgramDirectoryEntry($path, $size B)';
}

/// A program directory's root and its entries (§spec:program-library).
///
/// [root] is null when the directory is *unset* (grblHAL active profile with
/// no `programDirectory`). A non-null [root] with empty [entries] is a set
/// but *empty* folder. This distinction drives the Explorer's Open-Folder
/// placeholder versus its empty-folder state.
class ProgramDirectoryListing {
  /// Absolute path (grbl) or label (LinuxCNC) of the directory root, or null
  /// when no directory is configured.
  final String? root;

  /// Program files under [root]. Empty when the directory holds none, or
  /// when [root] is null.
  final List<ProgramDirectoryEntry> entries;

  /// Whether the operator can repoint this directory from the Explorer.
  ///
  /// True for the grblHAL local folder (a switch writes the profile's
  /// `programDirectory`). False for a controller-owned directory (LinuxCNC
  /// `nc_files`, resolved from `linuxcnc.ini`): repointing it would mean
  /// editing controller config, which Rove does not do — operators manage
  /// `PROGRAM_PREFIX` out-of-band (§spec:program-library). The Explorer hides
  /// its switch-folder action when this is false.
  final bool operatorSettable;

  /// Whether the listing waits for a connection: no backend is known, so no
  /// directory root can be resolved (§spec:program-library).
  final bool isAwaitingConnection;

  const ProgramDirectoryListing({
    required this.root,
    this.entries = const [],
    this.operatorSettable = true,
  }) : isAwaitingConnection = false;

  /// The unset listing — no directory configured (grblHAL, operator-settable).
  const ProgramDirectoryListing.unset()
    : root = null,
      entries = const [],
      operatorSettable = true,
      isAwaitingConnection = false;

  /// The listing before a connection: no backend, so no directory to list.
  const ProgramDirectoryListing.awaitingConnection()
    : root = null,
      entries = const [],
      operatorSettable = false,
      isAwaitingConnection = true;

  /// Whether no directory is configured (the Open-Folder placeholder case).
  bool get isUnset => root == null && !isAwaitingConnection;
}

/// A program-directory list or fetch failed (§spec:program-library).
class ProgramDirectoryException implements Exception {
  final String message;

  const ProgramDirectoryException(this.message);

  @override
  String toString() => 'ProgramDirectoryException: $message';
}

/// Decodes the program at [path] from its UTF-8 [bytes].
///
/// Throws [ProgramDirectoryException] naming the problem and the remedy
/// when the bytes are not UTF-8, as a file saved in a legacy code page is.
String decodeProgramText(List<int> bytes, String path) {
  try {
    return utf8.decode(bytes);
  } on FormatException {
    throw ProgramDirectoryException(
      '$path is not UTF-8 text. Save it as UTF-8 and load it again.',
    );
  }
}
