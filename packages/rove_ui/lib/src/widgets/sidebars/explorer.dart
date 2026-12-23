import 'package:file_picker/file_picker.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:logging/logging.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:workbench_shell/workbench_shell.dart';

import '../../theming/layout_constants.dart';

final _log = Logger('Explorer');

/// Explorer pane — directory tree of the active program folder
/// (§spec:program-library).
///
/// Renders the [FileManagementBloc]'s flat listing as a collapsible tree
/// (directories are trees, not flat lists): each [ProgramDirectoryEntry.path]
/// is a `/`-separated relative path grouped into folders and files. Tapping a
/// file dispatches [FileManagementSelectEntry] (loads into the 3D view +
/// overlay + run flow); the selected file is highlighted.
///
/// When the grblHAL program directory is unset ([FileManagementState.directoryUnset]),
/// the pane shows an Open-Folder placeholder whose action invokes the native
/// folder picker and writes the choice to the active profile
/// ([ProfileManagementUpdateRequested]). When a directory is set, the header
/// carries switch-folder and refresh actions.
/// Before a connection ([FileManagementState.directoryAwaitingConnection]),
/// the pane says to connect: the backend decides where programs live.
/// Explorer view-stack spec: a single merged view (§spec:workbench-shell-ui-primitives).
///
/// Explorer is single-purpose, so its lone view merges with the container —
/// no container pane header, body fills the sidebar. The folder-name header is
/// dynamic ([FileManagementState.directoryName]), so it stays inside the
/// reactive [Explorer] body as a standalone [WorkbenchViewPane] rather than a
/// static container-pane title.
WorkbenchViewContainerSpec explorerSpec() => const WorkbenchViewContainerSpec(
  mergeSingleView: true,
  views: [
    WorkbenchViewDescriptor(
      id: 'explorer',
      title: 'Explorer',
      bodyBuilder: _explorerBody,
    ),
  ],
);

Widget _explorerBody(BuildContext context) => const Explorer();

class Explorer extends StatelessWidget {
  const Explorer({super.key});

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<FileManagementBloc, FileManagementState>(
      builder: (context, state) {
        return SingleChildScrollView(
          padding: const EdgeInsets.all(
            WorkbenchLayoutConstants.spacingSize160,
          ),
          child: Column(
            crossAxisAlignment: .start,
            children: [
              // Name the section after the program folder (the root basename),
              // the way VS Code names the open workspace — and "No folder
              // opened" when none is set, never a redundant second "Explorer".
              WorkbenchViewPane(
                title: state.directoryAwaitingConnection
                    ? 'Not connected'
                    : state.directoryName ?? 'No folder opened',
                infoTooltip: 'Programs in the active program directory',
                child: _buildBody(context, state),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildBody(BuildContext context, FileManagementState state) {
    if (state.directoryAwaitingConnection) {
      return _AwaitingConnectionPlaceholder();
    }
    if (state.directoryUnset) {
      return _OpenFolderPlaceholder();
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildHeaderActions(context, state),
        const SizedBox(height: WorkbenchLayoutConstants.spacingSize80),
        if (state.isEmpty)
          _buildEmptyFolder(context)
        else
          _DirectoryTree(state: state),
      ],
    );
  }

  /// Header row: refresh always, plus switch-folder only when the directory is
  /// operator-settable (the grblHAL local folder). A controller-owned directory
  /// (LinuxCNC `nc_files`) is not repointed from Rove (§spec:program-library),
  /// so switch-folder is hidden there — refresh alone re-lists it.
  Widget _buildHeaderActions(BuildContext context, FileManagementState state) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        if (state.directoryOperatorSettable)
          IconButton(
            tooltip: 'Switch folder',
            onPressed: state.isLoading ? null : () => _switchFolder(context),
            icon: const Icon(
              Symbols.folder_open_rounded,
              size: WorkbenchLayoutConstants.iconMd,
            ),
          ),
        IconButton(
          tooltip: 'Refresh',
          onPressed: state.isLoading ? null : () => _refresh(context),
          icon: const Icon(
            Symbols.refresh_rounded,
            size: WorkbenchLayoutConstants.iconMd,
          ),
        ),
      ],
    );
  }

  Widget _buildEmptyFolder(BuildContext context) {
    final ct = context.workbenchTheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(WorkbenchLayoutConstants.spacingSize240),
      child: Column(
        children: [
          Icon(
            Symbols.folder_rounded,
            size: RoveLayoutConstants.iconXxl,
            color: ct.descriptionMuted,
          ),
          const SizedBox(height: WorkbenchLayoutConstants.spacingSize120),
          Text(
            'This folder is empty',
            style: ct.labelText.copyWith(color: ct.descriptionForeground),
          ),
        ],
      ),
    );
  }

  void _refresh(BuildContext context) {
    context.read<FileManagementBloc>().add(const FileManagementLoadDirectory());
  }

  Future<void> _switchFolder(BuildContext context) async {
    await pickProgramFolder(context);
  }
}

/// Placeholder shown before a connection: the backend, and so the program
/// directory, is unknown until one opens (§spec:program-library). The
/// guidance ladder carries the Connect action.
class _AwaitingConnectionPlaceholder extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final ct = context.workbenchTheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(WorkbenchLayoutConstants.spacingSize240),
      child: Column(
        children: [
          Icon(
            Symbols.link_off_rounded,
            size: RoveLayoutConstants.iconXxl,
            color: ct.descriptionMuted,
          ),
          const SizedBox(height: WorkbenchLayoutConstants.spacingSize120),
          Text(
            'Connect to browse programs',
            textAlign: TextAlign.center,
            style: ct.labelText.copyWith(color: ct.descriptionForeground),
          ),
        ],
      ),
    );
  }
}

/// Open-Folder placeholder shown when no program directory is configured
/// (grblHAL with an unset `programDirectory`). The action invokes the native
/// folder picker and writes the result to the active profile. Disabled when
/// no active profile exists (a profile must be created first).
class _OpenFolderPlaceholder extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final ct = context.workbenchTheme;
    return BlocBuilder<ProfileManagementBloc, ProfileManagementState>(
      builder: (context, profileState) {
        final hasProfile = profileState.activeProfile != null;
        return Container(
          width: double.infinity,
          padding: const EdgeInsets.all(
            WorkbenchLayoutConstants.spacingSize240,
          ),
          child: Column(
            children: [
              Icon(
                Symbols.folder_open_rounded,
                size: RoveLayoutConstants.iconXxl,
                color: ct.descriptionMuted,
              ),
              const SizedBox(height: WorkbenchLayoutConstants.spacingSize120),
              Text(
                hasProfile
                    ? 'No program folder selected'
                    : 'Create a machine profile first',
                textAlign: TextAlign.center,
                style: ct.labelText.copyWith(color: ct.descriptionForeground),
              ),
              const SizedBox(height: WorkbenchLayoutConstants.spacingSize120),
              TextButton.icon(
                onPressed: hasProfile ? () => pickProgramFolder(context) : null,
                icon: const Icon(
                  Symbols.folder_open_rounded,
                  size: WorkbenchLayoutConstants.iconMd,
                ),
                label: const Text('Open Folder'),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Collapsible directory tree built from the flat [FileManagementState.entries].
///
/// Each entry's `/`-separated relative path is split into segments and merged
/// into a folder/file tree. Folders are [ExpansionTile]s (expanded by default);
/// files are tappable rows that dispatch [FileManagementSelectEntry].
class _DirectoryTree extends StatelessWidget {
  final FileManagementState state;

  const _DirectoryTree({required this.state});

  @override
  Widget build(BuildContext context) {
    final root = _TreeNode.root();
    for (final entry in state.entries) {
      // Listings are files only (both backends); folders fall out of the
      // `/`-separated paths via addFile.
      root.addFile(entry);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: root.children.values.map((node) {
        return _buildNode(context, node, depth: 0);
      }).toList(),
    );
  }

  Widget _buildNode(
    BuildContext context,
    _TreeNode node, {
    required int depth,
  }) {
    if (node.isFile) {
      return _FileRow(entry: node.entry!, state: state, depth: depth);
    }
    return _FolderRow(node: node, state: state, depth: depth);
  }
}

/// A folder node — collapsible, expanded by default, with its children
/// rendered indented beneath it.
class _FolderRow extends StatefulWidget {
  final _TreeNode node;
  final FileManagementState state;
  final int depth;

  const _FolderRow({
    required this.node,
    required this.state,
    required this.depth,
  });

  @override
  State<_FolderRow> createState() => _FolderRowState();
}

class _FolderRowState extends State<_FolderRow> {
  bool _expanded = true;

  @override
  Widget build(BuildContext context) {
    final ct = context.workbenchTheme;
    final indent = widget.depth * WorkbenchLayoutConstants.spacingSize160;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InkWell(
          onTap: () => setState(() => _expanded = !_expanded),
          child: Padding(
            padding: EdgeInsets.only(
              left: indent,
              top: WorkbenchLayoutConstants.spacingSize40,
              bottom: WorkbenchLayoutConstants.spacingSize40,
            ),
            child: Row(
              children: [
                Icon(
                  _expanded
                      ? Symbols.expand_more_rounded
                      : Symbols.chevron_right_rounded,
                  size: WorkbenchLayoutConstants.iconMd,
                  color: ct.descriptionMuted,
                ),
                Icon(
                  Symbols.folder_rounded,
                  size: WorkbenchLayoutConstants.iconMd,
                  color: ct.descriptionForeground,
                ),
                const SizedBox(width: WorkbenchLayoutConstants.spacingSize80),
                Expanded(
                  child: Text(
                    widget.node.name,
                    style: ct.bodyText.copyWith(
                      fontWeight: FontWeight.w600,
                      color: ct.foreground,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        if (_expanded)
          ...widget.node.children.values.map((child) {
            if (child.isFile) {
              return _FileRow(
                entry: child.entry!,
                state: widget.state,
                depth: widget.depth + 1,
              );
            }
            return _FolderRow(
              node: child,
              state: widget.state,
              depth: widget.depth + 1,
            );
          }),
      ],
    );
  }
}

/// A file leaf row — tappable, dispatches [FileManagementSelectEntry], and
/// highlights when it is the selected file.
class _FileRow extends StatelessWidget {
  final ProgramDirectoryEntry entry;
  final FileManagementState state;
  final int depth;

  const _FileRow({
    required this.entry,
    required this.state,
    required this.depth,
  });

  @override
  Widget build(BuildContext context) {
    final ct = context.workbenchTheme;
    final isSelected = state.selectedFile?.path == entry.path;
    final indent = depth * WorkbenchLayoutConstants.spacingSize160;
    return InkWell(
      // A run holds its program until it ends, so no other program may be
      // picked meanwhile (§spec:program-library).
      onTap: state.isLoading || !state.canModifyFileList
          ? null
          : () => context.read<FileManagementBloc>().add(
              FileManagementSelectEntry(entry),
            ),
      child: Container(
        decoration: BoxDecoration(
          color: isSelected ? ct.focusBorderSubtle : null,
          borderRadius: WorkbenchLayoutConstants.controlsRadius,
        ),
        padding: EdgeInsets.only(
          left: indent,
          top: WorkbenchLayoutConstants.spacingSize40,
          bottom: WorkbenchLayoutConstants.spacingSize40,
          right: WorkbenchLayoutConstants.spacingSize80,
        ),
        child: Row(
          children: [
            const SizedBox(width: WorkbenchLayoutConstants.iconMd),
            Icon(
              Symbols.description_rounded,
              size: WorkbenchLayoutConstants.iconMd,
              color: isSelected ? ct.focusBorder : ct.descriptionMuted,
            ),
            const SizedBox(width: WorkbenchLayoutConstants.spacingSize80),
            Expanded(
              child: Text(
                _leafName(entry.path),
                style: ct.bodyText.copyWith(
                  fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
                  color: isSelected ? ct.focusBorder : ct.foreground,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  static String _leafName(String path) {
    final i = path.lastIndexOf('/');
    return i == -1 ? path : path.substring(i + 1);
  }
}

/// A node in the in-memory directory tree assembled from flat entry paths.
///
/// A node is a file when [entry] is non-null; otherwise it is a folder whose
/// [children] are keyed by their segment name (insertion order preserved).
class _TreeNode {
  final String name;
  final ProgramDirectoryEntry? entry;
  final Map<String, _TreeNode> children = {};

  _TreeNode._(this.name, this.entry);

  factory _TreeNode.root() => _TreeNode._('', null);

  bool get isFile => entry != null;

  /// Insert [entry] into the tree, creating intermediate folders.
  void addFile(ProgramDirectoryEntry entry) {
    final segments = entry.path.split('/').where((s) => s.isNotEmpty).toList();
    if (segments.isEmpty) return;
    var node = this;
    for (var i = 0; i < segments.length - 1; i++) {
      node = node.children.putIfAbsent(
        segments[i],
        () => _TreeNode._(segments[i], null),
      );
    }
    final leaf = segments.last;
    node.children[leaf] = _TreeNode._(leaf, entry);
  }
}

/// Invoke the native folder picker and, on a non-null result, write the chosen
/// path to the active profile's `programDirectory`. The [FileManagementBloc]
/// auto-refreshes off the active-profile stream, so the listing repopulates.
/// No-op when there is no active profile. Reports a folder Rove cannot read
/// programs from to the operator, and leaves the profile unchanged.
Future<void> pickProgramFolder(BuildContext context) async {
  final profileBloc = context.read<ProfileManagementBloc>();
  final active = profileBloc.state.activeProfile;
  if (active == null) return;
  final Uri? folder;
  try {
    folder = await FilePicker.pickDirectory();
  } on Exception catch (e) {
    _log.warning('Folder pick failed', e);
    if (context.mounted) _reportFolderNotSet(context);
    return;
  }
  if (folder == null) return; // User cancelled
  if (!context.mounted) return;
  final path = programFolderPath(folder);
  if (path == null) {
    _log.warning('Picked folder has no file path: scheme=${folder.scheme}');
    _reportFolderNotSet(context);
    return;
  }
  profileBloc.add(
    ProfileManagementUpdateRequested(
      profileId: active.id,
      change: (profile) => profile.copyWith(programDirectory: path),
    ),
  );
}

/// Returns the file path of [folder] as `programDirectory` holds it, without
/// the trailing separator a directory URI carries. Returns null when [folder]
/// names no file path, as an Android `content://` URI does.
///
/// [windows] picks the path style, and defaults to the running platform's.
@visibleForTesting
String? programFolderPath(Uri folder, {bool? windows}) {
  if (!folder.isScheme('file')) return null;
  final path = folder.toFilePath(windows: windows);
  final isRoot = path == '/' || _windowsDriveRoot.hasMatch(path);
  final endsInSeparator = path.endsWith('/') || path.endsWith(r'\');
  return endsInSeparator && !isRoot ? path.substring(0, path.length - 1) : path;
}

final _windowsDriveRoot = RegExp(r'^[A-Za-z]:\\$');

/// Tells the operator that the program folder is unchanged.
void _reportFolderNotSet(BuildContext context) {
  final taskId = UserTaskIds.profileOperationFailedFor('set program folder');
  const summary =
      'Rove cannot read programs from this folder. Choose another folder.';
  context.read<EventJournal>().publish(
    OperatorEvent(
      subject: EventSubject(EventKind.operation, taskId),
      source: .profileManager,
      summary: summary,
      attention: UserTask(
        id: taskId,
        type: .error,
        source: .profileManager,
        title: 'Program Folder Not Set',
        description: summary,
        defaultAction: dismissAction,
      ),
      deliver: true,
    ),
  );
}
