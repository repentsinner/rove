import 'dart:io';

import 'package:rove_domain/rove_domain.dart';

import 'link_session_holder.dart';

/// Program directory source over the LOCAL filesystem
/// (§spec:program-library), for a controller that owns no remote
/// filesystem: the operator points the active
/// profile's `programDirectory` at a local folder, and the Explorer browses
/// it directly.
///
/// When the active profile has no `programDirectory`, [list] returns the
/// unset listing — the Explorer's Open-Folder placeholder.
class LocalProgramDirectorySource implements ProgramDirectorySource {
  static const _gCodeExtensions = {'nc', 'gcode', 'ngc', 'tap'};

  final ProfileRepository _profileRepository;

  LocalProgramDirectorySource({required ProfileRepository profileRepository})
    : _profileRepository = profileRepository;

  @override
  Future<ProgramDirectoryListing> list() async {
    final root = await _root();
    if (root == null) return const ProgramDirectoryListing.unset();

    final directory = Directory(root);
    if (!directory.existsSync()) {
      // A configured-but-absent directory is a set, empty folder, not unset:
      // the operator chose it; the Explorer shows it empty, not Open-Folder.
      return ProgramDirectoryListing(root: root);
    }

    final entries = <ProgramDirectoryEntry>[];
    try {
      // Walk recursively, matching the bridge's directory traversal. Symlinks
      // are not followed.
      await for (final entity in directory.list(
        recursive: true,
        followLinks: false,
      )) {
        if (entity is! File) continue;
        final ext = _extensionOf(entity.path);
        if (!_gCodeExtensions.contains(ext)) continue;
        final relative = _relative(root, entity.path);
        entries.add(
          ProgramDirectoryEntry(path: relative, size: entity.lengthSync()),
        );
      }
    } on FileSystemException catch (error) {
      throw ProgramDirectoryException(
        'cannot read program directory $root: ${error.message}',
      );
    }

    return ProgramDirectoryListing(root: root, entries: entries);
  }

  @override
  Future<GCodeFile> fetch(ProgramDirectoryEntry entry) async {
    final root = await _root();
    if (root == null) {
      throw ProgramDirectoryException(
        'no program directory configured: cannot fetch ${entry.path}',
      );
    }
    final absolute = '$root${Platform.pathSeparator}${_native(entry.path)}';
    final file = File(absolute);
    final List<int> bytes;
    try {
      bytes = await file.readAsBytes();
    } on FileSystemException catch (error) {
      throw ProgramDirectoryException(
        'cannot read ${entry.path}: ${error.message}',
      );
    }
    return GCodeFile.fromContent(
      filename: entry.filename,
      content: decodeProgramText(bytes, entry.path),
      path: absolute,
    );
  }

  Future<String?> _root() async {
    final profile = await _profileRepository.getActiveProfile();
    final directory = profile?.programDirectory;
    if (directory == null || directory.isEmpty) return null;
    return directory;
  }

  static String _extensionOf(String path) {
    final dot = path.lastIndexOf('.');
    if (dot == -1) return '';
    return path.substring(dot + 1).toLowerCase();
  }

  static String _relative(String root, String absolute) {
    var rel = absolute;
    if (rel.startsWith(root)) {
      rel = rel.substring(root.length);
    }
    // Strip a leading separator and normalize to `/`.
    rel = rel.replaceAll(Platform.pathSeparator, '/');
    if (rel.startsWith('/')) rel = rel.substring(1);
    return rel;
  }

  static String _native(String relative) =>
      relative.replaceAll('/', Platform.pathSeparator);
}

/// The [ProgramDirectorySource] of the connected link's session
/// (§spec:backend-seam). The Explorer holds this one source for the life
/// of the app, and the backend it resolves to is invisible above this
/// seam.
class SessionProgramDirectorySource implements ProgramDirectorySource {
  final LinkSessionHolder _sessions;

  SessionProgramDirectorySource({required LinkSessionHolder sessions})
    : _sessions = sessions;

  /// Lists the connected controller's directory, or returns the
  /// awaiting-connection listing while no link is connected.
  @override
  Future<ProgramDirectoryListing> list() async {
    final session = _sessions.connected;
    if (session == null) {
      return const ProgramDirectoryListing.awaitingConnection();
    }
    return session.programDirectory.list();
  }

  @override
  Future<GCodeFile> fetch(ProgramDirectoryEntry entry) async {
    final session = _sessions.connected;
    if (session == null) {
      throw const ProgramDirectoryException(
        'no active backend: cannot resolve the program directory',
      );
    }
    return session.programDirectory.fetch(entry);
  }
}
