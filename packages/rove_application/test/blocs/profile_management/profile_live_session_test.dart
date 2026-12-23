import 'package:rove_application/rove_application.dart';
import 'package:rove_application/src/use_cases/profile_management_use_case.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

import '../../support/in_memory_profile_repository.dart';

/// @spec §spec:profile-readiness — the binding to a profile is fixed for
/// the live session
/// @spec §spec:state-management — the bloc refuses what its controls
/// disable
void main() {
  final shop = MachineProfile(
    id: 'shop',
    name: 'Shop',
    controllerAddress: 'ws://shop.test:81',
  );
  final garage = MachineProfile(
    id: 'garage',
    name: 'Garage',
    controllerAddress: 'ws://garage.test:81',
  );

  late InMemoryProfileRepository profiles;
  late EventJournal journal;
  late SystemLifecycle lifecycle;
  late ProfileManagementBloc bloc;

  /// The titles of the tasks the bloc reported.
  List<String> reported() => [
    for (final entry in journal.state.entries)
      if (entry.event.attention case final task?) task.title,
  ];

  setUp(() async {
    profiles = InMemoryProfileRepository();
    await profiles.addProfile(shop);
    await profiles.addProfile(garage);
    await profiles.setActiveProfile(shop.id);
    journal = EventJournal();
    lifecycle = SystemLifecycle.disconnected();
    bloc = ProfileManagementBloc(
      ProfileManagementUseCase(profiles),
      journal,
      readLifecycle: () => lifecycle,
    );
    await pumpEventQueue();
    expect(bloc.state.activeProfile?.id, shop.id);
  });

  tearDown(() async {
    await bloc.close();
    await journal.close();
    await profiles.dispose();
  });

  test('switches the active profile while disconnected', () async {
    bloc.add(ProfileManagementSwitchRequested(garage.id));
    await pumpEventQueue();

    expect(profiles.activeProfile?.id, garage.id);
    expect(reported(), isEmpty);
  });

  final live = {
    'connecting': SystemLifecycle.connecting(),
    'initializing': SystemLifecycle.initializing(),
    'operational': SystemLifecycle.operational(),
  };
  for (final MapEntry(key: phase, value: liveLifecycle) in live.entries) {
    test('refuses a switch while $phase, and says why', () async {
      lifecycle = liveLifecycle;

      bloc.add(ProfileManagementSwitchRequested(garage.id));
      await pumpEventQueue();

      expect(profiles.activeProfile?.id, shop.id);
      expect(bloc.state.activeProfile?.id, shop.id);
      expect(reported(), ['Profile Not Switched']);
    });

    test('refuses to delete the active profile while $phase, and says '
        'why', () async {
      lifecycle = liveLifecycle;

      bloc.add(ProfileManagementDeleteRequested(shop.id));
      await pumpEventQueue();

      expect(profiles.activeProfile?.id, shop.id);
      expect(bloc.state.profiles.map((p) => p.id), contains(shop.id));
      expect(reported(), ['Profile Not Deleted']);
    });
  }

  test('deletes another profile while operational', () async {
    lifecycle = SystemLifecycle.operational();

    bloc.add(ProfileManagementDeleteRequested(garage.id));
    await pumpEventQueue();

    expect(bloc.state.profiles.map((p) => p.id), [shop.id]);
    expect(profiles.activeProfile?.id, shop.id);
    expect(reported(), isEmpty);
  });
}
