import 'dart:async';
import 'dart:io' show FileSystemException;

import 'package:cnc_machine_domain/testing.dart';
import 'package:gcode_core/gcode_core.dart' show Point;
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_application/src/blocs/machine_state_cubit.dart';
import 'package:rove_application/src/services/machine_initialization_service.dart';
import 'package:rove_application/src/services/machine_message_distributor.dart';
import 'package:rove_application/src/services/status_report_watchdog.dart';
import 'package:rove_application/src/use_cases/profile_management_use_case.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

import '../../support/in_memory_profile_repository.dart';

class _MockConnectionBloc extends Mock implements ConnectionBloc {
  final _controller = StreamController<CncConnectionState>.broadcast();
  CncConnectionState _state = const CncDisconnected();
  int _linkGeneration = 0;

  @override
  Stream<CncConnectionState> get stream => _controller.stream;

  /// The lifecycle's fact refresh reads the link's owner through these.
  @override
  CncConnectionState get connectionState => _state;

  @override
  int get linkGeneration => _linkGeneration;

  void emitState(CncConnectionState newState) {
    if (newState.linkOpen && !_state.linkOpen) _linkGeneration++;
    _state = newState;
    when(() => state).thenReturn(newState);
    _controller.add(newState);
  }

  Future<void> dispose() => _controller.close();
}

class _MockMachineStateCubit extends Mock implements MachineStateCubit {
  final StatusReportWatchdog _watchdog = StatusReportWatchdog(
    readLinkGeneration: _openLink,
  );

  @override
  Stream<MachineStateState> get stream => const Stream.empty();

  @override
  StatusReportWatchdog get watchdog => _watchdog;

  void dispose() => _watchdog.dispose();
}

class _MockMachineInitializationService extends Mock
    implements MachineInitializationService {}

class _MockMachineMessageDistributor extends Mock
    implements MachineMessageDistributor {}

class _MockCommunicationRepository extends Mock
    implements CommunicationRepository {}

class _MockUserTasksRepository extends Mock implements UserTasksRepository {}

class _FakeAppPreferencesRepository implements AppPreferencesRepository {
  AppPreferences stored = const AppPreferences();

  @override
  Future<AppPreferences> load() async => stored;

  @override
  Future<void> save(AppPreferences preferences) async {
    stored = preferences;
  }
}

/// One link, open for the whole test.
int? _openLink() => 1;

/// The profile repository owns the profiles and the active profile. The
/// profile bloc, the lifecycle, the fixture table and the pinned status
/// items read them from it, so a write by any of them reaches the others
/// (§spec:derived-state).
void main() {
  final shop = MachineProfile(
    id: 'shop',
    name: 'Shop',
    controllerAddress: 'controller.invalid',
    fixtureLabels: const {0: 'Shop vise'},
  );
  final garage = MachineProfile(
    id: 'garage',
    name: 'Garage',
    controllerAddress: 'controller.invalid',
    fixtureLabels: const {0: 'Garage plate'},
  );

  const shopHalPin = 'Pins & Signals/joint/0/pos-fb';
  const garageHalPin = 'Pins & Signals/spindle/0/speed-out';

  const connected = CncConnected(
    url: 'controller.invalid',
    machineStatus: .idle,
    backend: ControllerBackend.linuxCnc,
  );

  late InMemoryProfileRepository profiles;
  late ProfileManagementBloc profileBloc;
  late EventJournal journal;
  late _RecordingSaver saver;
  late _MockConnectionBloc connection;
  late _MockMachineStateCubit machineState;
  late _MockMachineInitializationService initService;
  late _MockUserTasksRepository userTasks;
  late StreamController<FixtureOffsetUpdate> offsets;
  late FixtureTableCubit fixtures;
  late SystemLifecycleCubit lifecycle;
  late AppPreferencesCubit preferences;
  late PinnedHalNamesProvider halNames;
  late PinnedStatusItemsCubit pinned;

  setUpAll(() {
    registerFallbackValue(UserTaskSource.profileManager);
    registerFallbackValue(<UserTask>[]);
  });

  setUp(() async {
    profiles = InMemoryProfileRepository();
    await profiles.addProfile(shop);
    await profiles.addProfile(garage);

    userTasks = _MockUserTasksRepository();
    journal = EventJournal();
    saver = _RecordingSaver();
    profileBloc = ProfileManagementBloc(
      ProfileManagementUseCase(profiles),
      journal,
      readLifecycle: SystemLifecycle.disconnected,
      documentSaver: saver,
    );

    connection = _MockConnectionBloc();
    when(() => connection.state).thenReturn(const CncDisconnected());
    machineState = _MockMachineStateCubit();
    when(
      () => machineState.state,
    ).thenReturn(const MachineStateUpdated(status: .idle));
    initService = _MockMachineInitializationService();
    when(() => initService.isInitializationComplete).thenReturn(true);
    when(() => initService.isCommandGated).thenReturn(false);

    final distributor = _MockMachineMessageDistributor();
    offsets = StreamController<FixtureOffsetUpdate>.broadcast();
    when(
      () => distributor.fixtureOffsetUpdates,
    ).thenAnswer((_) => offsets.stream);
    when(
      () => distributor.firmwareWelcomeUpdates,
    ).thenAnswer((_) => const Stream.empty());
    fixtures = FixtureTableCubit(
      distributor,
      _MockCommunicationRepository(),
      profileRepository: profiles,
      link: FakeConnectionStateProvider.opened(),
    );

    lifecycle = SystemLifecycleCubit(
      connectionBloc: connection,
      machineStateCubit: machineState,
      machineInitializationService: initService,
      userTasksRepository: userTasks,
      profileRepository: profiles,
    );

    preferences = AppPreferencesCubit(
      _FakeAppPreferencesRepository()
        ..stored = const AppPreferences().copyWith(
          pinnedItemKeys: {
            'Shop': [shopHalPin],
            'Garage': [garageHalPin],
          },
        ),
    );
    halNames = PinnedHalNamesProvider();
    pinned = PinnedStatusItemsCubit(
      preferencesCubit: preferences,
      halNamesProvider: halNames,
      profileRepository: profiles,
    );

    await pumpEventQueue();
  });

  tearDown(() async {
    await pinned.close();
    await preferences.close();
    await lifecycle.close();
    await fixtures.close();
    await offsets.close();
    await profileBloc.close();
    await connection.dispose();
    machineState.dispose();
    await profiles.dispose();
  });

  Future<void> connect() async {
    connection.emitState(connected);
    await pumpEventQueue();
  }

  test('the bloc shows the profiles the repository holds', () {
    expect(profileBloc.state, isA<ProfileManagementLoaded>());
    expect(profileBloc.state.activeProfile, shop);
  });

  /// @spec §spec:derived-state — an export saves the profile's document
  /// where the operator chooses; its outcome is an event, and no state
  /// holds the document
  test('an export saves the document and says where', () async {
    profileBloc.add(ProfileManagementExportRequested(shop.id));
    await pumpEventQueue();

    expect(saver.saved, hasLength(1));
    expect(saver.saved.single.document.content, isNotEmpty);
    expect(profileBloc.state, isA<ProfileManagementLoaded>());
    final outcome = journal.state.entries.last.event;
    expect(outcome.summary, contains('shop-export.json'));
    expect(outcome.deliver, isTrue);
  });

  test('a cancelled save exports nothing and says nothing', () async {
    saver.answer = null;
    final before = journal.state.entries.length;

    profileBloc.add(ProfileManagementExportRequested(shop.id));
    await pumpEventQueue();

    expect(profileBloc.state, isA<ProfileManagementLoaded>());
    expect(journal.state.entries, hasLength(before));
  });

  test('a save that fails reports it', () async {
    saver.fails = true;

    profileBloc.add(ProfileManagementExportRequested(shop.id));
    await pumpEventQueue();

    expect(profileBloc.state, isA<ProfileManagementLoaded>());
    expect(attentionTasks(journal.state.entries), hasLength(1));
  });

  /// @spec §spec:state-management — the bloc is ready for the next
  /// operation after an export
  test('an edit requested after an export is carried out', () async {
    profileBloc.add(ProfileManagementExportRequested(shop.id));
    await pumpEventQueue();
    expect(profileBloc.state, isA<ProfileManagementLoaded>());
    expect(profileBloc.state.activeProfile, shop);
    expect(profileBloc.state.profiles, [shop, garage]);

    profileBloc.add(
      DestinationCreateRequested(
        profileId: shop.id,
        name: 'Vise',
        position: Point.xyz(1, 2, 3),
      ),
    );
    await pumpEventQueue();

    expect(profiles.activeProfile?.namedDestinations, hasLength(1));
    expect(profileBloc.state.activeProfile?.namedDestinations, hasLength(1));
  });

  test('a detected backend the lifecycle records survives the bloc\'s next '
      'edit', () async {
    await connect();
    expect(profiles.activeProfile?.detectedBackend, ControllerBackend.linuxCnc);

    profileBloc.add(
      DestinationCreateRequested(
        profileId: shop.id,
        name: 'Vise',
        position: Point.xyz(1, 2, 3),
      ),
    );
    await pumpEventQueue();

    expect(profiles.activeProfile?.namedDestinations, hasLength(1));
    expect(profiles.activeProfile?.detectedBackend, ControllerBackend.linuxCnc);
    expect(
      profileBloc.state.activeProfile?.detectedBackend,
      ControllerBackend.linuxCnc,
    );
  });

  test('the lifecycle reads the profile name from the repository', () async {
    await connect();

    expect(lifecycle.state.lifecycle.isOperational, isTrue);
    expect(lifecycle.state.profileName, 'Shop');
  });

  test('a fixture label edited while connected shows at once', () async {
    await connect();
    expect(fixtures.state.slots[0]?.label, 'Shop vise');

    profileBloc.add(
      ProfileManagementUpdateRequested(
        profileId: shop.id,
        change: (profile) =>
            profile.copyWith(fixtureLabels: const {0: 'Soft jaws'}),
      ),
    );
    await pumpEventQueue();

    expect(fixtures.state.slots[0]?.label, 'Soft jaws');
  });

  test('an edit the UI made before the lifecycle recorded the backend keeps '
      'both', () async {
    // The settings form builds its edit from the profile as the bloc last
    // emitted it, before the lifecycle records the backend.
    final captured = profileBloc.state.activeProfile!;
    final edit = ProfileManagementUpdateRequested(
      profileId: captured.id,
      change: (profile) => profile.copyWith(clearanceHeightOffset: 7),
    );
    await connect();
    expect(profiles.activeProfile?.detectedBackend, ControllerBackend.linuxCnc);

    profileBloc.add(edit);
    await pumpEventQueue();

    expect(profiles.activeProfile?.clearanceHeightOffset, 7);
    expect(profiles.activeProfile?.detectedBackend, ControllerBackend.linuxCnc);
  });

  test('two edits sent at once to different fields both survive', () async {
    profileBloc
      ..add(
        ProfileManagementUpdateRequested(
          profileId: shop.id,
          change: (profile) => profile.copyWith(clearanceHeightOffset: 7),
        ),
      )
      ..add(
        ProfileManagementUpdateRequested(
          profileId: shop.id,
          change: (profile) =>
              profile.copyWith(controllerAddress: 'other.invalid'),
        ),
      );
    await pumpEventQueue();

    expect(profiles.activeProfile?.clearanceHeightOffset, 7);
    expect(profiles.activeProfile?.controllerAddress, 'other.invalid');
    expect(profileBloc.state.activeProfile, profiles.activeProfile);
  });

  test('the lifecycle records the backend once per link', () async {
    await connect();
    connection.emitState(
      const CncConnected(
        url: 'controller.invalid',
        machineStatus: .running,
        backend: ControllerBackend.grblHal,
      ),
    );
    await pumpEventQueue();

    expect(profiles.updates, 1);
    expect(profiles.activeProfile?.detectedBackend, ControllerBackend.linuxCnc);
  });

  test('a label joins an offset the controller reports later', () async {
    await connect();
    offsets.add(
      FixtureOffsetUpdate(gCodeNumber: 54, offset: Point.xyz(10, 20, 30)),
    );
    await pumpEventQueue();

    final slot = fixtures.state.slots[0];
    expect(slot?.offset, Point.xyz(10, 20, 30));
    expect(slot?.label, 'Shop vise');
  });

  test('a profile switch while connected updates the name, the labels and '
      'the pinned HAL names', () async {
    await connect();
    expect(halNames.names, ['joint.0.pos-fb']);

    profileBloc.add(ProfileManagementSwitchRequested(garage.id));
    await pumpEventQueue();

    expect(lifecycle.state.profileName, 'Garage');
    expect(fixtures.state.slots[0]?.label, 'Garage plate');
    expect(pinned.state.profileName, 'Garage');
    expect(halNames.names, ['spindle.0.speed-out']);
  });

  test('a failed backend write leaves the profile as it was, and the next '
      'connection writes it', () async {
    profiles.failWrites = true;
    await connect();

    expect(profiles.activeProfile?.detectedBackend, isNull);
    expect(profileBloc.state.activeProfile, shop);

    connection.emitState(const CncDisconnected());
    await pumpEventQueue();
    profiles.failWrites = false;
    await connect();

    expect(profiles.activeProfile?.detectedBackend, ControllerBackend.linuxCnc);
  });

  test(
    'a failed edit leaves the bloc showing what the repository holds',
    () async {
      profiles.failWrites = true;

      profileBloc.add(
        ProfileManagementUpdateRequested(
          profileId: shop.id,
          change: (profile) =>
              profile.copyWith(fixtureLabels: const {0: 'Soft jaws'}),
        ),
      );
      await pumpEventQueue();

      expect(profileBloc.state, isA<ProfileManagementLoaded>());
      expect(profileBloc.state.activeProfile, shop);
      expect(fixtures.state.slots[0]?.label, 'Shop vise');
    },
  );
}

/// Saves to a place it names, as a save dialog the operator answers.
class _RecordingSaver implements ProfileDocumentSaver {
  final List<({ProfileDocument document, String filename})> saved = [];

  /// The name the operator saves under; null cancels the dialog.
  String? answer = 'shop-export.json';
  bool fails = false;

  @override
  Future<String?> save(ProfileDocument document, String filename) async {
    if (fails) throw const FileSystemException('disk full');
    if (answer == null) return null;
    saved.add((document: document, filename: filename));
    return answer;
  }
}
