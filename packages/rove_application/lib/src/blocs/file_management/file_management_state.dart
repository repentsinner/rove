import 'dart:collection';

import 'package:equatable/equatable.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:meta/meta.dart';
import 'package:rove_domain/rove_domain.dart';

/// Modal snapshots frozen by [_freezeSnapshots].
final class _FrozenSnapshots extends UnmodifiableListView<GCodeModalState> {
  _FrozenSnapshots(super.source);
}

/// Freeze [snapshots] once. Snapshots this function already froze pass
/// through, so a state derived from another (copyWith) shares the selected
/// file's snapshots instead of copying them, and the overlay can key its
/// rebuild on their identity (§spec:widget-rebuild-scope).
List<GCodeModalState> _freezeSnapshots(List<GCodeModalState> snapshots) =>
    snapshots is _FrozenSnapshots
    ? snapshots
    : _FrozenSnapshots(List.of(snapshots));

/// State for the directory-backed file-management bloc (§spec:program-library).
///
/// Holds the current backend's program-directory [entries] (the browsable
/// listing) and at most one [selectedFile] (fetched, processed, and rendered).
/// [directoryUnset] is true when no directory is configured (grblHAL with an
/// unset `programDirectory`) — the Explorer's Open-Folder placeholder, distinct
/// from a configured-but-empty folder (not unset, empty entries).
@immutable
class FileManagementState extends Equatable {
  /// Entries in the current backend's program directory.
  final List<ProgramDirectoryEntry> entries;

  /// Whether no program directory is configured (Open-Folder placeholder).
  final bool directoryUnset;

  /// Whether the listing waits for a connection: no backend is known before
  /// one, so there is no directory to list (§spec:program-library).
  final bool directoryAwaitingConnection;

  /// Whether the operator can repoint the directory from the Explorer's
  /// switch-folder action. True for the grblHAL local folder; false for a
  /// controller-owned directory (LinuxCNC `nc_files`), which Rove does not
  /// repoint (§spec:program-library). The Explorer hides switch-folder when
  /// false.
  final bool directoryOperatorSettable;

  /// Absolute path of the program directory root — the grblHAL local folder or
  /// the LinuxCNC controller's `PROGRAM_PREFIX`. Null when unset. The Explorer
  /// labels its header with the basename (see [directoryName]).
  final String? directoryRoot;

  /// The program the file repository holds selected, null when it holds
  /// none. The repository owns the selection, and the bloc shows its value
  /// (§spec:derived-state).
  final GCodeFile? selectedFile;
  final bool isLoading;

  /// Whether file operations are allowed.
  ///
  /// False when the machine is in an active feature state (executing,
  /// jogging, holding, tool changing). Derived from [SystemLifecycleCubit].
  final bool canModifyFileList;

  /// Precomputed per-line modal state snapshots for the selected file.
  ///
  /// Computed once on selection via [GCodeModalStateTracker.buildSnapshots]
  /// and cached here so widget `build()` methods never recompute the array.
  final List<GCodeModalState> modalSnapshots;

  FileManagementState({
    List<ProgramDirectoryEntry> entries = const [],
    this.directoryUnset = false,
    this.directoryAwaitingConnection = false,
    this.directoryOperatorSettable = true,
    this.directoryRoot,
    this.selectedFile,
    this.isLoading = false,
    this.canModifyFileList = true,
    List<GCodeModalState> modalSnapshots = const [],
  }) : entries = List.unmodifiable(entries),
       modalSnapshots = _freezeSnapshots(modalSnapshots);

  FileManagementState copyWith({
    List<ProgramDirectoryEntry>? entries,
    bool? directoryUnset,
    bool? directoryAwaitingConnection,
    bool? directoryOperatorSettable,
    String? directoryRoot,
    bool clearDirectoryRoot = false,
    GCodeFile? selectedFile,
    bool clearSelectedFile = false,
    bool? isLoading,
    bool? canModifyFileList,
    List<GCodeModalState>? modalSnapshots,
  }) {
    return FileManagementState(
      entries: entries ?? this.entries,
      directoryUnset: directoryUnset ?? this.directoryUnset,
      directoryAwaitingConnection:
          directoryAwaitingConnection ?? this.directoryAwaitingConnection,
      directoryOperatorSettable:
          directoryOperatorSettable ?? this.directoryOperatorSettable,
      directoryRoot: clearDirectoryRoot
          ? null
          : directoryRoot ?? this.directoryRoot,
      selectedFile: clearSelectedFile
          ? null
          : selectedFile ?? this.selectedFile,
      isLoading: isLoading ?? this.isLoading,
      canModifyFileList: canModifyFileList ?? this.canModifyFileList,
      modalSnapshots: modalSnapshots ?? this.modalSnapshots,
    );
  }

  @override
  List<Object?> get props => [
    entries,
    directoryUnset,
    directoryAwaitingConnection,
    directoryOperatorSettable,
    directoryRoot,
    selectedFile,
    isLoading,
    canModifyFileList,
    modalSnapshots,
  ];

  /// The Explorer header label — the program directory's folder name (the
  /// basename of [directoryRoot]), or null when unset/unknown so the header
  /// falls back to "Explorer" (§spec:program-library).
  String? get directoryName {
    if (directoryUnset || directoryAwaitingConnection) return null;
    final root = directoryRoot;
    if (root == null || root.isEmpty) return null;
    final trimmed = root.endsWith('/')
        ? root.substring(0, root.length - 1)
        : root;
    final slash = trimmed.lastIndexOf('/');
    return slash == -1 ? trimmed : trimmed.substring(slash + 1);
  }

  /// Whether the listing is empty.
  bool get isEmpty => entries.isEmpty;

  /// Whether a file is currently selected.
  bool get hasSelection => selectedFile != null;

  @override
  String toString() =>
      'FileManagementState { entries: ${entries.length}, '
      'unset: $directoryUnset, '
      'awaitingConnection: $directoryAwaitingConnection, '
      'selectedFile: ${selectedFile?.filename}, isLoading: $isLoading }';
}
