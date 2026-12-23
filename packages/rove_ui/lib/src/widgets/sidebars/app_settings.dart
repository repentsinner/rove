import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:logging/logging.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:workbench_shell/workbench_shell.dart';

import '../../slots/slot_registry.dart';
import '../../theming/semantic_button_style.dart';
import '../destinations/destination_card.dart';
import '../form_controls.dart';
import '../owned_text_field.dart';
import '../section_content.dart';
import '../sidebar_sections/inlay_hint_settings_section.dart';

final _log = Logger('AppSettings');

/// App Settings sidebar view-stack: machine profiles and application
/// preferences rendered as a collapsible, height-apportioned pane stack
/// by the workbench_shell view container.
WorkbenchViewContainerSpec appSettingsSpec() => WorkbenchViewContainerSpec(
  views: [
    WorkbenchViewDescriptor(
      id: 'machine-profile',
      title: 'Machine Profile',
      infoTooltip: 'Select and configure machine-specific parameters',
      bodyBuilder: (_) => const _MachineProfilePane(),
    ),
    WorkbenchViewDescriptor(
      id: 'application',
      title: 'Application',
      infoTooltip:
          'App-wide preferences that apply across all machine profiles',
      bodyBuilder: (_) => const _ApplicationPane(),
    ),
  ],
);

/// Thin public host retained for existing widget tests, which mount
/// [AppSettings] directly. Renders the panes via the same container the
/// primary sidebar uses. Production wires the panes through [appSettingsSpec].
class AppSettings extends StatelessWidget {
  const AppSettings({super.key});

  @override
  Widget build(BuildContext context) {
    return WorkbenchViewContainer(views: appSettingsSpec().views);
  }
}

/// Machine Profile pane — active profile selection, management, and
/// profile-specific configuration. Reacts to [ProfileManagementBloc] state.
class _MachineProfilePane extends StatefulWidget {
  const _MachineProfilePane();

  @override
  State<_MachineProfilePane> createState() => _MachineProfilePaneState();
}

class _MachineProfilePaneState extends State<_MachineProfilePane> {
  @override
  Widget build(BuildContext context) {
    // A completed operation is an event the bloc publishes to the journal,
    // which a toast delivers (§spec:event-journal); no state holds it.
    return BlocBuilder<ProfileManagementBloc, ProfileManagementState>(
      builder: (context, profileState) {
        if (profileState is ProfileManagementLoading ||
            profileState is ProfileManagementInitial) {
          return const Center(child: CircularProgressIndicator());
        }

        if (profileState is ProfileManagementEmpty) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(
                WorkbenchLayoutConstants.spacingSize240,
              ),
              child: Column(
                mainAxisAlignment: .center,
                children: [
                  Icon(
                    Symbols.precision_manufacturing_rounded,
                    size: 64,
                    color: context.workbenchTheme.descriptionForeground,
                  ),
                  const SizedBox(
                    height: WorkbenchLayoutConstants.spacingSize160,
                  ),
                  Text(
                    'No Machine Profiles',
                    style: context.workbenchTheme.bodyText.copyWith(
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(
                    height: WorkbenchLayoutConstants.spacingSize80,
                  ),
                  Text(
                    'Create your first machine profile to get started.\nYou\'ll need the WebSocket address of your CNC controller.',
                    textAlign: .center,
                    style: context.workbenchTheme.bodyText.copyWith(
                      color: context.workbenchTheme.descriptionForeground,
                    ),
                  ),
                  const SizedBox(
                    height: WorkbenchLayoutConstants.spacingSize240,
                  ),
                  FilledButton.icon(
                    onPressed: () => _showNewProfileDialog(context),
                    icon: const Icon(Symbols.add_rounded),
                    label: const Text('Create First Profile'),
                    style: semanticButtonStyle(
                      context,
                      ButtonRole.primaryAction,
                    ),
                  ),
                ],
              ),
            ),
          );
        }

        // The bloc's state owns the active profile and the list, whichever
        // operation it describes (§spec:state-management).
        final currentProfile = profileState.activeProfile;
        if (currentProfile == null) {
          return const Center(child: CircularProgressIndicator());
        }

        // The binding to a profile is fixed for the live session, as on
        // the connection surface (§spec:profile-readiness). The lifecycle
        // emits with every machine mode; the pane reads only this answer.
        return BlocSelector<SystemLifecycleCubit, SystemLifecycleState, bool>(
          selector: (state) => state.lifecycle.mayChangeActiveProfile,
          builder: (context, mayChangeActiveProfile) => Padding(
            padding: const EdgeInsets.all(
              WorkbenchLayoutConstants.spacingSize160,
            ),
            child: _buildMachineProfileContent(
              currentProfile,
              profileState.profiles,
              mayChangeActiveProfile: mayChangeActiveProfile,
            ),
          ),
        );
      },
    );
  }

  Widget _buildMachineProfileContent(
    MachineProfile currentProfile,
    List<MachineProfile> availableProfiles, {
    required bool mayChangeActiveProfile,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Profile Dropdown
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(
            horizontal: WorkbenchLayoutConstants.spacingSize120,
            vertical: WorkbenchLayoutConstants.spacingSize80,
          ),
          decoration: BoxDecoration(
            border: Border.fromBorderSide(
              BorderSide(
                color: context.workbenchTheme.panelBorderOrTransparent,
              ),
            ),
            borderRadius: WorkbenchLayoutConstants.controlsRadius,
            color: context.workbenchTheme.inputBackground,
          ),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<String>(
              value: availableProfiles.any((p) => p.id == currentProfile.id)
                  ? currentProfile.id
                  : availableProfiles.first.id,
              isDense: true,
              dropdownColor: context.workbenchTheme.dropdownBackground,
              style: context.workbenchTheme.bodyText,
              items: availableProfiles.map((MachineProfile profile) {
                return DropdownMenuItem<String>(
                  value: profile.id,
                  child: Text(profile.name),
                );
              }).toList(),
              onChanged: mayChangeActiveProfile
                  ? (profileId) {
                      if (profileId != null && profileId != currentProfile.id) {
                        context.read<ProfileManagementBloc>().add(
                          ProfileManagementSwitchRequested(profileId),
                        );
                      }
                    }
                  : null,
            ),
          ),
        ),

        const SizedBox(height: WorkbenchLayoutConstants.spacingSize160),

        // Profile Management Buttons
        Row(
          children: [
            Expanded(
              child: RoveActionButton(
                icon: Symbols.add_rounded,
                label: 'New',
                onPressed: () => _showNewProfileDialog(context),
              ),
            ),
            const SizedBox(width: WorkbenchLayoutConstants.spacingSize80),
            Expanded(
              child: RoveActionButton(
                icon: Symbols.content_copy_rounded,
                label: 'Copy',
                onPressed: () => _copyCurrentProfile(),
              ),
            ),
            const SizedBox(width: WorkbenchLayoutConstants.spacingSize80),
            Expanded(
              child: RoveActionButton(
                icon: Symbols.delete_rounded,
                label: 'Delete',
                // Deleting the active profile makes another one active.
                onPressed: mayChangeActiveProfile
                    ? () => _deleteCurrentProfile(currentProfile)
                    : null,
              ),
            ),
          ],
        ),

        const SizedBox(height: WorkbenchLayoutConstants.spacingSize120),

        // Import/Export Buttons
        Row(
          children: [
            Expanded(
              child: RoveActionButton(
                icon: Symbols.download_rounded,
                label: 'Export',
                onPressed: () => context.read<ProfileManagementBloc>().add(
                  ProfileManagementExportRequested(currentProfile.id),
                ),
              ),
            ),
            const SizedBox(width: WorkbenchLayoutConstants.spacingSize80),
            Expanded(
              child: RoveActionButton(
                icon: Symbols.upload_rounded,
                label: 'Import',
                onPressed: () => _importProfile(),
              ),
            ),
          ],
        ),

        const SizedBox(height: WorkbenchLayoutConstants.spacingSize240),

        // Profile Name
        _SettingsTextField(
          key: _profileFieldKey(currentProfile, 'name'),
          label: 'Profile Name',
          value: currentProfile.name,
          onCommit: (value) {
            context.read<ProfileManagementBloc>().add(
              ProfileManagementUpdateRequested(
                profileId: currentProfile.id,
                change: (profile) => profile.copyWith(name: value),
              ),
            );
            return true;
          },
        ),

        const SizedBox(height: WorkbenchLayoutConstants.spacingSize160),

        // Controller Address
        _SettingsTextField(
          key: _profileFieldKey(currentProfile, 'controller-address'),
          label: 'Controller Address',
          value: currentProfile.controllerAddress,
          onCommit: (value) {
            context.read<ProfileManagementBloc>().add(
              ProfileManagementUpdateRequested(
                profileId: currentProfile.id,
                change: (profile) => profile.copyWith(controllerAddress: value),
              ),
            );
            return true;
          },
          placeholder: 'ws://192.168.1.100:80',
        ),

        // Detected controller backend (§spec:backend-detection): informational display
        // data recorded on connect — never a connection selector.
        if (currentProfile.detectedBackend case final backend?) ...[
          const SizedBox(height: WorkbenchLayoutConstants.spacingSize80),
          Text(
            'Detected controller: ${backend.displayName}',
            style: context.workbenchTheme.bodyText.copyWith(
              color: context.workbenchTheme.descriptionForeground,
            ),
          ),
        ],

        const SizedBox(height: WorkbenchLayoutConstants.spacingSize160),

        // Program Folder (grblHAL): operator program directory on the
        // controller host — the Rove analog of LinuxCNC PROGRAM_PREFIX
        // (§spec:program-library). Read-only display + folder picker so
        // operators select a real directory rather than typing a path.
        _buildProgramDirectoryField(currentProfile),

        const SizedBox(height: WorkbenchLayoutConstants.spacingSize160),

        // Well-known destinations (Tool Setter, TLS Pre/Post Pause)
        RoveSubsection(
          title: 'Automation Destinations',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: WellKnownDestinationKind.values
                .map(
                  (kind) =>
                      _buildWellKnownDestinationSection(currentProfile, kind),
                )
                .toList(),
          ),
        ),

        const SizedBox(height: WorkbenchLayoutConstants.spacingSize160),

        // User-created destinations
        _buildDestinationManagement(currentProfile: currentProfile),

        const SizedBox(height: WorkbenchLayoutConstants.spacingSize160),

        // Routing settings
        RoveSubsection(
          title: 'Routing',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [_buildRoutingControls(currentProfile)],
          ),
        ),

        const SizedBox(height: WorkbenchLayoutConstants.spacingSize160),

        // Operator side (§spec:camera-front-bias)
        RoveSubsection(
          title: 'Operator Side',
          child: _buildMachineFrontControl(currentProfile),
        ),
      ],
    );
  }

  /// Keys a text field by the profile and the field it edits, so a field
  /// starts from the profile's value when the active profile changes.
  static Key _profileFieldKey(MachineProfile profile, String field) =>
      ValueKey('profile-field:${profile.id}:$field');

  /// Names of the sides the operator can work from.
  static const _machineFronts = [
    ('−Y (default)', MachineFront.negativeY),
    ('+Y', MachineFront.positiveY),
    ('+X', MachineFront.positiveX),
    ('−X', MachineFront.negativeX),
  ];

  /// Which side of the machine the operator works from. The 3D view treats
  /// it as the front: default views, navigation cube, and dimensions.
  Widget _buildMachineFrontControl(MachineProfile currentProfile) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _settingsDropdown<MachineFront>(
          context,
          value: currentProfile.machineFront,
          items: [
            for (final (label, front) in _machineFronts)
              DropdownMenuItem(value: front, child: Text(label)),
          ],
          onChanged: (front) {
            if (front == null || front == currentProfile.machineFront) return;
            context.read<ProfileManagementBloc>().add(
              ProfileManagementUpdateRequested(
                profileId: currentProfile.id,
                change: (profile) => profile.copyWith(machineFront: front),
              ),
            );
          },
        ),
        const SizedBox(height: WorkbenchLayoutConstants.spacingSize40),
        Text(
          'The machine axis that points toward you. The 3D view looks from '
          'this side and labels it FRONT.',
          style: context.workbenchTheme.smallText.copyWith(
            color: context.workbenchTheme.descriptionForeground,
          ),
        ),
      ],
    );
  }

  Widget _buildRoutingControls(MachineProfile currentProfile) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SettingsTextField(
          key: _profileFieldKey(currentProfile, 'clearance-height-offset'),
          label: 'Clearance Height Offset (mm)',
          value: currentProfile.clearanceHeightOffset > 0.0
              ? currentProfile.clearanceHeightOffset.toString()
              : '',
          placeholder: '0 = disabled',
          onCommit: (value) {
            final parsed = double.tryParse(value);
            final clamped = parsed != null && parsed > 0.0 ? parsed : 0.0;
            if (clamped == currentProfile.clearanceHeightOffset) return false;
            context.read<ProfileManagementBloc>().add(
              ProfileManagementUpdateRequested(
                profileId: currentProfile.id,
                change: (profile) =>
                    profile.copyWith(clearanceHeightOffset: clamped),
              ),
            );
            return true;
          },
        ),
        const SizedBox(height: WorkbenchLayoutConstants.spacingSize40),
        Text(
          'Distance from Z home defining the safe clearance zone for full-speed jogging. 0 = disabled.',
          style: context.workbenchTheme.smallText.copyWith(
            color: context.workbenchTheme.descriptionForeground,
          ),
        ),
        if (context.read<SlotRegistry>().build(context, .proRouteSettings)
            case final widget?) ...[
          const SizedBox(height: WorkbenchLayoutConstants.spacingSize120),
          widget,
        ],
      ],
    );
  }

  /// Program Folder (grblHAL): read-only display of the selected operator
  /// program directory plus a "Choose Folder" button invoking the native
  /// folder picker. The Rove analog of LinuxCNC PROGRAM_PREFIX
  /// (§spec:program-library).
  Widget _buildProgramDirectoryField(MachineProfile currentProfile) {
    final theme = context.workbenchTheme;
    final directory = currentProfile.programDirectory;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Program Folder (grblHAL)', style: theme.labelText),
        const SizedBox(height: WorkbenchLayoutConstants.spacingSize40),
        Row(
          children: [
            Expanded(
              child: Text(
                directory ?? 'Not set',
                style: theme.bodyText.copyWith(
                  color: directory == null
                      ? theme.descriptionForeground
                      : theme.foreground,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: WorkbenchLayoutConstants.spacingSize80),
            RoveActionButton(
              icon: Symbols.folder_open_rounded,
              label: 'Choose Folder',
              onPressed: () => _pickProgramDirectory(currentProfile),
            ),
          ],
        ),
      ],
    );
  }

  Future<void> _pickProgramDirectory(MachineProfile currentProfile) async {
    final path = await FilePicker.getDirectoryPath();
    if (path == null) return; // User cancelled
    if (!mounted) return;
    context.read<ProfileManagementBloc>().add(
      ProfileManagementUpdateRequested(
        profileId: currentProfile.id,
        change: (profile) => profile.copyWith(programDirectory: path),
      ),
    );
  }

  Widget _buildDestinationManagement({required MachineProfile currentProfile}) {
    return RoveSubsection(
      title: 'Operator Destinations',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Cards for each named destination — same layout as well-known.
          ...currentProfile.namedDestinations.map(
            (destination) =>
                _buildNamedDestinationCard(currentProfile, destination),
          ),

          // Add destination — small FAB centered below the list.
          Center(
            child: FloatingActionButton.small(
              onPressed: () => _addNamedDestination(currentProfile),
              tooltip: 'Add Destination',
              backgroundColor: context.workbenchTheme.focusBorder,
              foregroundColor: context.workbenchTheme.foreground,
              elevation: 0,
              child: const Icon(Symbols.add_rounded),
            ),
          ),
        ],
      ),
    );
  }

  void _addNamedDestination(MachineProfile profile) {
    // Find a unique default name like "Destination", "Destination 2", ...
    final existing = profile.namedDestinations.map((d) => d.label).toSet();
    var name = 'Destination';
    var counter = 2;
    while (existing.contains(name)) {
      name = 'Destination $counter';
      counter++;
    }
    context.read<ProfileManagementBloc>().add(
      DestinationCreateRequested(
        profileId: profile.id,
        name: name,
        position: Point.zero(),
      ),
    );
  }

  Widget _buildNamedDestinationCard(
    MachineProfile profile,
    NamedDestination destination,
  ) {
    final bloc = context.read<ProfileManagementBloc>();
    return DestinationCard(
      key: _profileFieldKey(profile, 'destination:${destination.id}'),
      destination: destination,
      onEnabledChanged: (enabled) => bloc.add(
        DestinationUpdateRequested(
          profileId: profile.id,
          destinationId: destination.id,
          enabled: enabled,
        ),
      ),
      onLabelChanged: (label) => bloc.add(
        DestinationUpdateRequested(
          profileId: profile.id,
          destinationId: destination.id,
          name: label,
        ),
      ),
      onCoordinatesChanged: (coords) => bloc.add(
        DestinationUpdateRequested(
          profileId: profile.id,
          destinationId: destination.id,
          position: coords,
        ),
      ),
      onRemove: () => bloc.add(
        DestinationDeleteRequested(
          profileId: profile.id,
          destinationId: destination.id,
        ),
      ),
    );
  }

  Widget _buildWellKnownDestinationSection(
    MachineProfile profile,
    WellKnownDestinationKind kind,
  ) {
    final wk = profile.wellKnownDestinations[kind]!;
    final bloc = context.read<ProfileManagementBloc>();
    return DestinationCard(
      key: _profileFieldKey(profile, 'well-known:${kind.name}'),
      destination: wk,
      onEnabledChanged: (enabled) => bloc.add(
        WellKnownDestinationToggleRequested(
          profileId: profile.id,
          kind: kind,
          enabled: enabled,
        ),
      ),
      onLabelChanged: (label) => bloc.add(
        WellKnownDestinationLabelUpdated(
          profileId: profile.id,
          kind: kind,
          label: label,
        ),
      ),
      onCoordinatesChanged: (coords) => bloc.add(
        WellKnownDestinationCoordinatesUpdated(
          profileId: profile.id,
          kind: kind,
          coordinates: coords,
        ),
      ),
    );
  }

  void _showNewProfileDialog(BuildContext context) {
    final nameController = TextEditingController();
    final addressController = TextEditingController();
    final bloc = context.read<ProfileManagementBloc>();

    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: context.workbenchTheme.dropdownBackground,
        title: Text(
          'Create New Profile',
          style: context.workbenchTheme.labelText,
        ),
        content: SizedBox(
          width: 400,
          child: Column(
            mainAxisSize: .min,
            children: [
              TextField(
                controller: nameController,
                decoration: const InputDecoration(
                  labelText: 'Profile Name',
                  hintText: 'e.g., My CNC Router',
                ),
                style: context.workbenchTheme.bodyText,
              ),
              const SizedBox(height: WorkbenchLayoutConstants.spacingSize160),
              TextField(
                controller: addressController,
                decoration: const InputDecoration(
                  labelText: 'Controller Address',
                  hintText: 'ws://192.168.1.100:80',
                ),
                style: context.workbenchTheme.bodyText,
              ),
              const SizedBox(height: WorkbenchLayoutConstants.spacingSize120),
              Text(
                'Enter the WebSocket address of your CNC controller.\nThis is usually ws://[IP_ADDRESS]:80',
                style: context.workbenchTheme.captionText,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text('Cancel', style: context.workbenchTheme.captionText),
          ),
          FilledButton(
            onPressed: () {
              final name = nameController.text.trim();
              final address = addressController.text.trim();

              if (name.isNotEmpty && address.isNotEmpty) {
                bloc.add(
                  ProfileManagementCreateRequested(
                    name: name,
                    controllerAddress: address,
                  ),
                );
                Navigator.of(context).pop();
              }
            },
            style: semanticButtonStyle(context, ButtonRole.primaryAction),
            child: Text('Create', style: context.workbenchTheme.labelText),
          ),
        ],
      ),
    );
  }

  void _copyCurrentProfile() {
    final bloc = context.read<ProfileManagementBloc>();
    final currentProfile = bloc.state.activeProfile;
    if (currentProfile == null) return;
    final currentName = currentProfile.name;
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: context.workbenchTheme.dropdownBackground,
        title: Text('Copy Profile', style: context.workbenchTheme.labelText),
        content: TextField(
          decoration: InputDecoration(hintText: 'Copy of $currentName'),
          style: context.workbenchTheme.bodyText,
          onSubmitted: (name) {
            if (name.isNotEmpty) {
              bloc.add(
                ProfileManagementCopyRequested(
                  sourceProfileId: currentProfile.id,
                  newName: name,
                ),
              );
              Navigator.of(context).pop();
            }
          },
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text('Cancel', style: context.workbenchTheme.captionText),
          ),
        ],
      ),
    );
  }

  void _deleteCurrentProfile(MachineProfile profile) {
    final bloc = context.read<ProfileManagementBloc>();
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: context.workbenchTheme.dropdownBackground,
        title: Text('Delete Profile', style: context.workbenchTheme.labelText),
        content: Text(
          'Are you sure you want to delete "${profile.name}"?',
          style: context.workbenchTheme.captionText,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text('Cancel', style: context.workbenchTheme.captionText),
          ),
          TextButton(
            onPressed: () {
              bloc.add(ProfileManagementDeleteRequested(profile.id));
              Navigator.of(context).pop();
            },
            child: Text(
              'Delete',
              style: context.workbenchTheme.labelText.copyWith(
                color: context.workbenchTheme.errorForeground,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _importProfile() async {
    try {
      final picked = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: ['json'],
      );

      if (picked == null) return; // User cancelled

      final file = File(picked.path!);
      final jsonString = await file.readAsString();

      // The file's text is opaque here; the repository reads the format
      // and reports a file it cannot read.
      if (mounted) {
        context.read<ProfileManagementBloc>().add(
          ProfileManagementImportRequested(ProfileDocument(jsonString)),
        );
      }
    } on Exception catch (e) {
      _log.warning('Failed to read profile import file', e);
      if (mounted) {
        final taskId = UserTaskIds.profileOperationFailedFor('read file');
        final subject = EventSubject(EventKind.operation, taskId);
        final summary = 'Failed to read the profile file: $e';
        context.read<EventJournal>().publish(
          OperatorEvent(
            subject: subject,
            source: .profileManager,
            summary: summary,
            attention: UserTask(
              id: taskId,
              type: .error,
              source: .profileManager,
              title: 'Profile Not Imported',
              description: summary,
              defaultAction: dismissAction,
            ),
            deliver: true,
          ),
        );
      }
    }
  }
}

/// Application pane — app-wide preferences that are NOT tied to a
/// specific machine profile (inlay hints + display/theme settings).
class _ApplicationPane extends StatelessWidget {
  const _ApplicationPane();

  /// Fallback theme list when no [WorkbenchThemeController] is
  /// provided (e.g. isolated widget tests).
  static const _bundledThemes = [
    ('Dark 2026', '2026_dark.json'),
    ('Light 2026', '2026_light.json'),
    ('Dark Modern', 'dark_modern.json'),
    ('Light Modern', 'light_modern.json'),
    ('Dark+ (Visual Studio)', 'dark_plus.json'),
    ('Light+ (Visual Studio)', 'light_plus.json'),
    ('Monokai', 'monokai.json'),
    ('Solarized Dark', 'solarized_dark.json'),
    ('Solarized Light', 'solarized_light.json'),
  ];

  /// Visualizer variant options.
  static const _visualizerVariants = [
    ('Classic', 'classic'),
    ('High Contrast', 'highContrast'),
    ('Colorblind-Safe', 'colorblindSafe'),
  ];

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(WorkbenchLayoutConstants.spacingSize160),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const InlayHintSettingsSection(),
          const SizedBox(height: WorkbenchLayoutConstants.spacingSize160),
          _buildDisplaySection(context),
        ],
      ),
    );
  }

  /// Build dropdown items from the workbench controller when available,
  /// otherwise fall back to the hard-coded [_bundledThemes] list.
  List<DropdownMenuItem<String>> _themeDropdownItems(BuildContext context) {
    final controller = context.read<WorkbenchThemeController?>();
    if (controller != null) {
      return controller.availableThemes
          .map((t) => DropdownMenuItem(value: t.filename, child: Text(t.label)))
          .toList();
    }
    return _bundledThemes
        .map((t) => DropdownMenuItem(value: t.$2, child: Text(t.$1)))
        .toList();
  }

  /// Build dropdown items filtered to a specific [Brightness] from the
  /// workbench controller's registry, with a fallback to the hard-coded
  /// [_bundledThemes] list when no controller is available (isolated
  /// widget tests).
  List<DropdownMenuItem<String>> _themeDropdownItemsFor(
    BuildContext context,
    Brightness brightness,
  ) {
    final controller = context.read<WorkbenchThemeController?>();
    if (controller != null) {
      return controller.availableThemes
          .where((t) => t.brightness == brightness)
          .map((t) => DropdownMenuItem(value: t.filename, child: Text(t.label)))
          .toList();
    }
    // Fallback heuristic for tests with no controller: filename starts
    // with "dark" / "light" or contains the brightness substring.
    final wantsDark = brightness == Brightness.dark;
    return _bundledThemes
        .where((t) {
          final name = t.$2.toLowerCase();
          final isDark = name.contains('dark') || name.contains('monokai');
          return isDark == wantsDark;
        })
        .map((t) => DropdownMenuItem(value: t.$2, child: Text(t.$1)))
        .toList();
  }

  Widget _buildDisplaySection(BuildContext context) {
    final colors = context.workbenchTheme;
    return BlocBuilder<AppPreferencesCubit, AppPreferences>(
      builder: (context, prefs) {
        final isSystem = prefs.themeMode == AppThemeMode.system;
        return RoveSubsection(
          title: 'Display',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Theme mode (System / Light / Dark) — mirrors the
              // example app's "Auto detect color scheme" + manual
              // override semantics for workbench_shell §7.5.
              Text('Theme Mode', style: colors.labelText),
              const SizedBox(height: WorkbenchLayoutConstants.spacingSize40),
              _settingsDropdown<AppThemeMode>(
                context,
                value: prefs.themeMode,
                items: const [
                  DropdownMenuItem(
                    value: AppThemeMode.system,
                    child: Text('System'),
                  ),
                  DropdownMenuItem(
                    value: AppThemeMode.light,
                    child: Text('Light'),
                  ),
                  DropdownMenuItem(
                    value: AppThemeMode.dark,
                    child: Text('Dark'),
                  ),
                ],
                onChanged: (value) {
                  if (value != null) {
                    context.read<AppPreferencesCubit>().setThemeMode(value);
                    // Drive the workbench controller directly so chrome
                    // flips in the same frame as the dropdown.
                    final controller = context
                        .read<WorkbenchThemeController?>();
                    controller?.themeMode = switch (value) {
                      AppThemeMode.system => ThemeMode.system,
                      AppThemeMode.light => ThemeMode.light,
                      AppThemeMode.dark => ThemeMode.dark,
                    };
                  }
                },
              ),

              const SizedBox(height: WorkbenchLayoutConstants.spacingSize120),

              // Color theme — manual override. Disabled while Mode =
              // System; the active theme is paired to the OS through the
              // preferred-slot dropdowns below.
              Text(
                'Color Theme',
                style: colors.labelText.copyWith(
                  color: isSystem
                      ? colors.foreground.withValues(alpha: 0.55)
                      : null,
                ),
              ),
              const SizedBox(height: WorkbenchLayoutConstants.spacingSize40),
              _settingsDropdown<String>(
                context,
                value: prefs.colorThemeName,
                items: _themeDropdownItems(context),
                onChanged: isSystem
                    ? null
                    : (value) {
                        if (value != null) {
                          _selectTheme(context, value);
                        }
                      },
              ),

              const SizedBox(height: WorkbenchLayoutConstants.spacingSize120),

              // Preferred dark theme — used when Mode = System and the
              // OS is in dark mode, or when Mode = Dark.
              Text('Preferred Dark Theme', style: colors.labelText),
              const SizedBox(height: WorkbenchLayoutConstants.spacingSize40),
              _settingsDropdown<String>(
                context,
                value: prefs.preferredDark,
                items: _themeDropdownItemsFor(context, Brightness.dark),
                onChanged: (value) {
                  if (value != null) {
                    context.read<AppPreferencesCubit>().setPreferredDark(value);
                    final controller = context
                        .read<WorkbenchThemeController?>();
                    if (controller != null) {
                      controller.preferredDark = value;
                    }
                  }
                },
              ),

              const SizedBox(height: WorkbenchLayoutConstants.spacingSize120),

              // Preferred light theme — used when Mode = System and the
              // OS is in light mode, or when Mode = Light.
              Text('Preferred Light Theme', style: colors.labelText),
              const SizedBox(height: WorkbenchLayoutConstants.spacingSize40),
              _settingsDropdown<String>(
                context,
                value: prefs.preferredLight,
                items: _themeDropdownItemsFor(context, Brightness.light),
                onChanged: (value) {
                  if (value != null) {
                    context.read<AppPreferencesCubit>().setPreferredLight(
                      value,
                    );
                    final controller = context
                        .read<WorkbenchThemeController?>();
                    if (controller != null) {
                      controller.preferredLight = value;
                    }
                  }
                },
              ),

              const SizedBox(height: WorkbenchLayoutConstants.spacingSize120),

              // Visualizer variant
              Text('Visualizer Variant', style: colors.labelText),
              const SizedBox(height: WorkbenchLayoutConstants.spacingSize40),
              _settingsDropdown<String>(
                context,
                value: prefs.visualizerVariant,
                items: _visualizerVariants
                    .map(
                      (v) => DropdownMenuItem(value: v.$2, child: Text(v.$1)),
                    )
                    .toList(),
                onChanged: (value) {
                  if (value != null) {
                    context.read<AppPreferencesCubit>().setVisualizerVariant(
                      value,
                    );
                  }
                },
              ),
            ],
          ),
        );
      },
    );
  }

  /// Pick a specific theme — drives the workbench controller (which
  /// also updates its matching preferred slot) and persists the picked
  /// theme plus the resulting slot through the preferences cubit.
  void _selectTheme(BuildContext context, String filename) {
    final cubit = context.read<AppPreferencesCubit>();
    final controller = context.read<WorkbenchThemeController?>();
    cubit.setColorTheme(filename);
    if (controller != null) {
      // The controller's selectTheme also flips themeMode and updates
      // the preferred-light/dark slot for the picked brightness — mirror
      // that into persisted prefs so a restart resumes the same state.
      controller.selectTheme(filename).then((_) {
        cubit.setPreferredLight(controller.preferredLight);
        cubit.setPreferredDark(controller.preferredDark);
        cubit.setThemeMode(switch (controller.themeMode) {
          ThemeMode.system => AppThemeMode.system,
          ThemeMode.light => AppThemeMode.light,
          ThemeMode.dark => AppThemeMode.dark,
        });
      });
    }
  }
}

/// A labelled text field for one text value of a machine profile, which
/// [ProfileManagementBloc] owns. Key it by profile and field.
class _SettingsTextField extends StatelessWidget {
  final String label;
  final String value;

  /// Asks the bloc to take the edited text. Returns whether it asked for a
  /// change.
  final bool Function(String text) onCommit;
  final String? placeholder;

  const _SettingsTextField({
    super.key,
    required this.label,
    required this.value,
    required this.onCommit,
    this.placeholder,
  });

  @override
  Widget build(BuildContext context) {
    return OwnedTextField(
      value: value,
      onCommit: onCommit,
      builder: (context, controller, focusNode, submit) => RoveTextField(
        label: label,
        controller: controller,
        hintText: placeholder,
        focusNode: focusNode,
        onSubmitted: (_) => submit(),
      ),
    );
  }
}

/// A full-width settings dropdown in the workbench input style.
Widget _settingsDropdown<T>(
  BuildContext context, {
  required T value,
  required List<DropdownMenuItem<T>> items,
  required ValueChanged<T?>? onChanged,
}) {
  return Container(
    width: double.infinity,
    padding: const EdgeInsets.symmetric(
      horizontal: WorkbenchLayoutConstants.spacingSize120,
      vertical: WorkbenchLayoutConstants.spacingSize40,
    ),
    decoration: BoxDecoration(
      border: Border.all(color: context.workbenchTheme.inputBorder),
      borderRadius: WorkbenchLayoutConstants.controlsRadius,
      color: context.workbenchTheme.inputBackground,
    ),
    child: DropdownButtonHideUnderline(
      child: DropdownButton<T>(
        // Defensive: if the supplied value isn't in the items list
        // (e.g. a persisted preference for a theme no longer
        // bundled), pass null so the dropdown doesn't assert. The
        // user can pick a new value to re-seed the slot.
        value: items.any((it) => it.value == value) ? value : null,
        dropdownColor: context.workbenchTheme.dropdownBackground,
        style: context.workbenchTheme.labelText,
        isExpanded: true,
        isDense: true,
        items: items,
        onChanged: onChanged,
      ),
    ),
  );
}
