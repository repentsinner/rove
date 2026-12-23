import 'dart:async';

import 'package:cnc_machine_domain/testing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_infrastructure/src/repositories/settings_repository_impl.dart';

class _MockCommunicationRepository extends Mock
    implements CommunicationRepository {}

class _MockMessageDistributor extends Mock implements MessageDistributor {}

const _stepsSetting = 100;
const _travelSetting = 130;
const _generalGroup = 1;

SettingMetadataUpdate _metadata(int settingId) => SettingMetadataUpdate(
  rawMessage: '[SETTING:$settingId]',
  settingMetadata: SettingMetadata(settingId: settingId),
);

const _group = SettingGroupUpdate(
  rawMessage: '[SETTINGGROUP:$_generalGroup|0|General]',
  settingGroup: SettingGroup(id: _generalGroup, parentId: 0, name: 'General'),
);

const _metadataAnswered = QueryAnsweredUpdate(ControllerQuery.settingsMetadata);
const _groupsAnswered = QueryAnsweredUpdate(ControllerQuery.settingsGroups);

/// The state of a second link to the same address.
const _reconnected = CncConnected(
  url: FakeConnectionStateProvider.openedUrl,
  machineStatus: MachineStatus.idle,
  backend: ControllerBackend.grblHal,
);

/// @spec §spec:derived-state — the settings tables are the controller's,
/// keyed by the link generation and delimited by the reply to their query.
void main() {
  late StreamController<SettingMetadataUpdate> metadataUpdates;
  late StreamController<SettingGroupUpdate> groupUpdates;
  late StreamController<QueryAnsweredUpdate> answers;
  late FakeConnectionStateProvider link;
  late SettingsRepositoryImpl repository;

  setUp(() {
    metadataUpdates = StreamController.broadcast(sync: true);
    groupUpdates = StreamController.broadcast(sync: true);
    answers = StreamController.broadcast(sync: true);
    final distributor = _MockMessageDistributor();
    when(
      () => distributor.settingMetadataUpdates,
    ).thenAnswer((_) => metadataUpdates.stream);
    when(
      () => distributor.settingGroupUpdates,
    ).thenAnswer((_) => groupUpdates.stream);
    when(
      () => distributor.queryAnsweredUpdates,
    ).thenAnswer((_) => answers.stream);
    link = FakeConnectionStateProvider.opened();
    repository = SettingsRepositoryImpl(
      _MockCommunicationRepository(),
      distributor,
      link: link,
    );
  });

  tearDown(() async {
    await repository.dispose();
    await metadataUpdates.close();
    await groupUpdates.close();
    await answers.close();
    await link.close();
  });

  group('a table', () {
    test('is not taken until its query is answered', () {
      metadataUpdates.add(_metadata(_stepsSetting));
      groupUpdates.add(_group);

      expect(repository.metadata, isEmpty);
      expect(repository.groups, isEmpty);
      expect(repository.isMetadataLoaded, isFalse);
      expect(repository.isGroupsLoaded, isFalse);
    });

    test('holds every line that arrived before the answer', () {
      metadataUpdates
        ..add(_metadata(_stepsSetting))
        ..add(_metadata(_travelSetting));
      answers.add(_metadataAnswered);
      groupUpdates.add(_group);
      answers.add(_groupsAnswered);

      expect(repository.metadata.keys, [_stepsSetting, _travelSetting]);
      expect(repository.groups.keys, [_generalGroup]);
      expect(repository.isMetadataLoaded, isTrue);
      expect(repository.isGroupsLoaded, isTrue);
    });

    test('is delivered once, when its query is answered', () async {
      final delivered = <Map<int, SettingMetadata>>[];
      repository.metadataStream.listen(delivered.add);
      metadataUpdates
        ..add(_metadata(_stepsSetting))
        ..add(_metadata(_travelSetting));
      await pumpEventQueue();
      expect(delivered, isEmpty);

      answers.add(_metadataAnswered);
      await pumpEventQueue();
      expect(delivered.single.keys, [_stepsSetting, _travelSetting]);
    });

    test('is replaced whole by the next reply', () {
      metadataUpdates
        ..add(_metadata(_stepsSetting))
        ..add(_metadata(_travelSetting));
      answers.add(_metadataAnswered);
      metadataUpdates.add(_metadata(_travelSetting));
      answers.add(_metadataAnswered);

      expect(repository.metadata.keys, [_travelSetting]);
    });

    test('is not ended by the answer to the other table query', () {
      metadataUpdates.add(_metadata(_stepsSetting));
      answers.add(_groupsAnswered);

      expect(repository.metadata, isEmpty);
      expect(repository.isGroupsLoaded, isTrue);
    });
  });

  group('on the link boundary', () {
    setUp(() {
      metadataUpdates
        ..add(_metadata(_stepsSetting))
        ..add(_metadata(_travelSetting));
      answers.add(_metadataAnswered);
      groupUpdates.add(_group);
      answers.add(_groupsAnswered);
    });

    test('a closed link reads empty tables', () {
      link.emit(const CncDisconnected());

      expect(repository.metadata, isEmpty);
      expect(repository.groups, isEmpty);
      expect(repository.isMetadataLoaded, isFalse);
      expect(repository.isGroupsLoaded, isFalse);
    });

    test('the next link reads only what its own controller reports', () {
      link
        ..emit(const CncDisconnected())
        ..emit(_reconnected);
      expect(repository.metadata, isEmpty);

      metadataUpdates.add(_metadata(_travelSetting));
      answers.add(_metadataAnswered);
      expect(repository.metadata.keys, [_travelSetting]);
    });

    test('a table half arrived on one link is not finished on the next', () {
      metadataUpdates.add(_metadata(_stepsSetting));
      link
        ..emit(const CncDisconnected())
        ..emit(_reconnected);
      metadataUpdates.add(_metadata(_travelSetting));
      answers.add(_metadataAnswered);

      expect(repository.metadata.keys, [_travelSetting]);
    });

    test('lines that arrive on a closed link are dropped', () {
      link.emit(const CncDisconnected());
      metadataUpdates.add(_metadata(_stepsSetting));
      answers.add(_metadataAnswered);
      link.emit(_reconnected);

      expect(repository.metadata, isEmpty);
    });
  });
}
