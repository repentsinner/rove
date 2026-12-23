import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';
import 'package:rove_domain/rove_domain.dart';

/// Base class for file management events.
///
/// The bloc is a directory-backed listing with one selected file
/// (§spec:program-library): [FileManagementLoadDirectory] refreshes the
/// current backend's program directory into state; [FileManagementSelectEntry]
/// fetches an entry's bytes and renders it as the selected file.
@immutable
sealed class FileManagementEvent extends Equatable {
  const FileManagementEvent();

  @override
  List<Object?> get props => [];
}

/// Load (or refresh) the current backend's program directory listing.
///
/// Resolves via [ProgramDirectorySource.list]: grblHAL reads the active
/// profile's local `programDirectory`; LinuxCNC lists over the bridge. An
/// unset grblHAL directory yields an empty listing (the Open-Folder state).
final class FileManagementLoadDirectory extends FileManagementEvent {
  const FileManagementLoadDirectory();
}

/// Select a directory entry: fetch its bytes and render it.
///
/// Fetches via [ProgramDirectorySource.fetch], then runs the resulting
/// [GCodeFile] through the same select-and-process path the run flow reads
/// from — the selected file lands in [FileRepository] so program execution
/// finds it.
final class FileManagementSelectEntry extends FileManagementEvent {
  final ProgramDirectoryEntry entry;

  const FileManagementSelectEntry(this.entry);

  @override
  List<Object?> get props => [entry];
}

/// Clear the current file selection (does not change the listing).
// owns: the selected program, which the operator owns and asks to clear
final class FileManagementClearSelection extends FileManagementEvent {
  const FileManagementClearSelection();
}

/// The controller reports an open program at [controllerPath] (LinuxCNC
/// `stat.file`, §spec:linuxcnc-program-execution).
///
/// The loaded program is a projection of the controller's status, not of
/// Rove's own selection: when the controller opens a program — by a
/// Rove-initiated open, the native GUI, a pendant, or re-derived on reconnect
/// — Rove fetches its bytes from `nc_files` and renders it. The bloc resolves
/// [controllerPath] (controller-absolute) against the program-directory root
/// to a fetchable entry and renders it through the same path as an
/// operator-selected file. A report the selection or a fetch in flight
/// already answers is inert.
final class FileManagementProgramReported extends FileManagementEvent {
  final String controllerPath;

  const FileManagementProgramReported(this.controllerPath);

  @override
  List<Object?> get props => [controllerPath];
}

/// The file repository's selection changed, whoever changed it.
///
/// The bloc adds this event itself from the repository's selection stream.
/// Its handler is the one writer of the selection the state shows
/// (§spec:derived-state).
final class FileManagementSelectionChanged extends FileManagementEvent {
  const FileManagementSelectionChanged();
}

/// The control connection dropped while a controller-owned directory was
/// loaded. Resets the listing and selection to empty (§spec:program-library):
/// a LinuxCNC `nc_files` directory is a reactive view of state on the
/// controller, so it goes stale on disconnect. grblHAL's local directory is
/// independent of the link and is never cleared by this event.
final class FileManagementConnectionLost extends FileManagementEvent {
  const FileManagementConnectionLost();
}
