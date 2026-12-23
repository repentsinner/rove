import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_application/testing.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_infrastructure/src/repositories/user_tasks_repository_impl.dart';
import 'package:rove_presentation/rove_presentation.dart';

import '../utils/test_mocks.dart';

final _updateFailed = UserTaskIds.profileOperationFailedFor('update profile');

/// Profile failure tasks are event tasks (§spec:derived-state): each stays
/// in the Tasks panel until the operator dismisses it or the
/// failed operation is attempted again. The bloc, the task repository, the
/// event journal and the panel's view model are real.
void main() {
  final shop = MachineProfile(
    id: 'shop',
    name: 'Shop',
    controllerAddress: 'controller.invalid',
  );
  final garage = MachineProfile(
    id: 'garage',
    name: 'Garage',
    controllerAddress: 'controller.invalid',
  );

  late MockProfileRepository profiles;
  late UserTasksRepositoryImpl tasks;
  late EventJournal journal;
  late UserTasksCubit panel;
  late ProfileManagementBloc bloc;
  late MachineProfile active;

  /// Whether the store refuses each profile update.
  late bool refuseUpdates;

  setUp(() async {
    profiles = MockProfileRepository();
    tasks = UserTasksRepositoryImpl();
    journal = EventJournal();
    panel = UserTasksCubit(tasks, journal);
    active = shop;
    refuseUpdates = false;
    when(() => profiles.profiles).thenReturn([shop, garage]);
    when(() => profiles.activeProfile).thenAnswer((_) => active);
    when(
      () => profiles.getAllProfiles(),
    ).thenAnswer((_) async => [shop, garage]);
    when(() => profiles.getActiveProfile()).thenAnswer((_) async => active);
    when(
      () => profiles.profilesStream,
    ).thenAnswer((_) => const Stream<List<MachineProfile>>.empty());
    when(
      () => profiles.activeProfileStream,
    ).thenAnswer((_) => const Stream<MachineProfile?>.empty());
    when(() => profiles.updateProfile(any(), any())).thenAnswer((call) async {
      if (refuseUpdates) throw Exception('store refused the write');
      final change =
          call.positionalArguments[1]
              as MachineProfile Function(MachineProfile);
      return change(shop);
    });
    when(() => profiles.setActiveProfile(any())).thenAnswer((call) async {
      active = garage;
    });

    bloc = ProfileManagementBloc(
      ProfileManagementUseCase(profiles),
      journal,
      readLifecycle: SystemLifecycle.disconnected,
    );
    await pumpEventQueue();
    expect(bloc.state, isA<ProfileManagementLoaded>());
  });

  tearDown(() async {
    await bloc.close();
    await panel.close();
    await journal.close();
    tasks.dispose();
  });

  /// The ids the Tasks panel shows, once its owners' changes reach it.
  Future<List<String>> taskIds() async {
    await pumpEventQueue();

    return [for (final t in panel.state) t.id];
  }

  Future<void> update() async {
    bloc.add(
      ProfileManagementUpdateRequested(
        profileId: shop.id,
        change: (p) => p.copyWith(name: 'Shop floor'),
      ),
    );
    await pumpEventQueue();
  }

  Future<void> failUpdate() async {
    refuseUpdates = true;
    await update();
  }

  test('a failed save stays in the panel after the handler ends', () async {
    await failUpdate();

    expect(await taskIds(), [_updateFailed]);
  });

  test('a successful retry of the save clears its failure', () async {
    await failUpdate();

    refuseUpdates = false;
    await update();

    expect(await taskIds(), isEmpty);
  });

  test('a failed retry of the save replaces its failure', () async {
    await failUpdate();
    await failUpdate();

    expect(await taskIds(), [_updateFailed]);
  });

  test('a different operation that succeeds keeps the save failure', () async {
    await failUpdate();

    bloc.add(ProfileManagementSwitchRequested(garage.id));
    await pumpEventQueue();

    expect(active, garage);
    expect(await taskIds(), [_updateFailed]);
  });
}
