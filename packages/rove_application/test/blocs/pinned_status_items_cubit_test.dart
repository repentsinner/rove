import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

import '../support/in_memory_profile_repository.dart';

/// Fake repository that records the last saved preferences so the cubit's
/// persistence can be asserted without SharedPreferences.
class _FakeAppPreferencesRepository implements AppPreferencesRepository {
  AppPreferences stored = const AppPreferences();

  @override
  Future<AppPreferences> load() async => stored;

  @override
  Future<void> save(AppPreferences preferences) async {
    stored = preferences;
  }
}

/// The key a saved pin stored as [stored].
PinnedItemKey _k(String stored) => PinnedItemKey.parse(stored);

/// The keys saved pins stored as [stored].
List<PinnedItemKey> _keys(List<String> stored) => stored.map(_k).toList();

void main() {
  group(
    'PinnedStatusItemsCubit.halNamesOf (pinned HAL names for sampling)',
    () {
      test('maps Pins & Signals keys to their dotted HAL names', () {
        expect(
          PinnedStatusItemsCubit.halNamesOf(
            _keys([
              'Pins & Signals/axis/x/pos-cmd',
              'Pins & Signals/spindle-speed',
            ]),
          ),
          ['axis.x.pos-cmd', 'spindle-speed'],
        );
      });

      test('excludes curated (non-HAL) pins — only HAL nodes are sampled', () {
        expect(
          PinnedStatusItemsCubit.halNamesOf(
            _keys([
              'Realtime Status/Position/X',
              'Pins & Signals/joint/0/pos-fb',
              'Safety/E-Stop',
            ]),
          ),
          ['joint.0.pos-fb'],
        );
      });

      test('is empty when nothing HAL-backed is pinned', () {
        expect(
          PinnedStatusItemsCubit.halNamesOf(
            _keys(['Realtime Status/Position/X']),
          ),
          isEmpty,
        );
      });
    },
  );

  group('PinnedStatusItemsCubit pin/unpin/reorder', () {
    late _FakeAppPreferencesRepository repo;
    late AppPreferencesCubit prefs;
    late InMemoryProfileRepository profiles;

    MachineProfile profileNamed(String name) =>
        MachineProfile(id: name, name: name, controllerAddress: 'x.invalid');

    Future<AppPreferencesCubit> seededPrefs(AppPreferences seed) async {
      repo.stored = seed;
      final cubit = AppPreferencesCubit(repo);
      // Let the async _load() complete.
      await Future<void>.delayed(Duration.zero);
      return cubit;
    }

    setUp(() async {
      profiles = InMemoryProfileRepository();
      await profiles.addProfile(profileNamed('Shapeoko'));
      repo = _FakeAppPreferencesRepository();
      prefs = AppPreferencesCubit(repo);
      await Future<void>.delayed(Duration.zero);
    });

    tearDown(() async {
      await prefs.close();
      await profiles.dispose();
    });

    PinnedStatusItemsCubit build({AppPreferencesCubit? preferencesCubit}) {
      return PinnedStatusItemsCubit(
        preferencesCubit: preferencesCubit ?? prefs,
        halNamesProvider: PinnedHalNamesProvider(),
        profileRepository: profiles,
      );
    }

    test('initial state has no pins for the active profile', () async {
      final cubit = build();
      expect(cubit.state.profileName, 'Shapeoko');
      expect(cubit.state.pinnedKeys, isEmpty);
      await cubit.close();
    });

    test('pin adds a key and persists it under the active profile', () async {
      final cubit = build();
      await cubit.pin(_k('Realtime Status/Position/X'));

      expect(cubit.state.pinnedKeys, _keys(['Realtime Status/Position/X']));
      expect(cubit.isPinned(_k('Realtime Status/Position/X')), isTrue);
      expect(repo.stored.pinnedItemKeys['Shapeoko'], [
        'Realtime Status/Position/X',
      ]);
      await cubit.close();
    });

    test('pinning the same key twice is idempotent', () async {
      final cubit = build();
      await cubit.pin(_k('Safety/E-Stop'));
      await cubit.pin(_k('Safety/E-Stop'));
      expect(cubit.state.pinnedKeys, _keys(['Safety/E-Stop']));
      await cubit.close();
    });

    test('unpin removes a key and persists the removal', () async {
      final cubit = build();
      await cubit.pin(_k('Safety/E-Stop'));
      await cubit.unpin(_k('Safety/E-Stop'));
      expect(cubit.state.pinnedKeys, isEmpty);
      expect(repo.stored.pinnedItemKeys['Shapeoko'], isEmpty);
      await cubit.close();
    });

    test('reorder moves a key up and persists the new order', () async {
      final cubit = build();
      await cubit.pin(_k('a'));
      await cubit.pin(_k('b'));
      await cubit.pin(_k('c'));
      // Move 'c' (index 2) to the front (index 0).
      await cubit.reorder(2, 0);
      expect(cubit.state.pinnedKeys, _keys(['c', 'a', 'b']));
      expect(repo.stored.pinnedItemKeys['Shapeoko'], ['c', 'a', 'b']);
      await cubit.close();
    });

    test('reorder moves a key down (onReorderItem semantics)', () async {
      final cubit = build();
      await cubit.pin(_k('a'));
      await cubit.pin(_k('b'));
      await cubit.pin(_k('c'));
      // Move 'a' (index 0) to the end. onReorderItem reports newIndex after
      // removal, so the destination index is 2.
      await cubit.reorder(0, 2);
      expect(cubit.state.pinnedKeys, _keys(['b', 'c', 'a']));
      await cubit.close();
    });

    test('pins are scoped per profile', () async {
      final seeded = await seededPrefs(
        const AppPreferences().copyWith(
          pinnedItemKeys: {
            'Shapeoko': ['a'],
            'Other': ['x', 'y'],
          },
        ),
      );
      await profiles.addProfile(profileNamed('Other'));
      final cubit = PinnedStatusItemsCubit(
        preferencesCubit: seeded,
        halNamesProvider: PinnedHalNamesProvider(),
        profileRepository: profiles,
      );
      expect(cubit.state.pinnedKeys, _keys(['a']));

      // The repository owns the active profile; the pins follow it.
      await profiles.setActiveProfile('Other');
      await pumpEventQueue();
      expect(cubit.state.pinnedKeys, _keys(['x', 'y']));

      // No active profile -> no pins.
      await profiles.deleteProfile('Shapeoko');
      await profiles.deleteProfile('Other');
      await pumpEventQueue();
      expect(cubit.state.pinnedKeys, isEmpty);

      await cubit.close();
      await seeded.close();
    });

    test('saved pins load as keys and their HAL names reach the poll at '
        'once', () async {
      final seeded = await seededPrefs(
        const AppPreferences().copyWith(
          pinnedItemKeys: {
            'Shapeoko': [
              'Realtime Status/Position/X',
              'Pins & Signals/axis/x/pos-cmd',
            ],
          },
        ),
      );
      final provider = PinnedHalNamesProvider();
      final cubit = PinnedStatusItemsCubit(
        preferencesCubit: seeded,
        halNamesProvider: provider,
        profileRepository: profiles,
      );
      expect(cubit.state.pinnedKeys, const [
        PinnedRowKey(['Realtime Status', 'Position', 'X']),
        PinnedHalKey(['axis', 'x', 'pos-cmd']),
      ]);
      expect(provider.names, ['axis.x.pos-cmd']);

      // A save writes the same stored form back, so the pins still resolve
      // after the next launch.
      await cubit.pin(_k('Safety/E-Stop'));
      expect(seeded.state.pinnedItemKeys['Shapeoko'], [
        'Realtime Status/Position/X',
        'Pins & Signals/axis/x/pos-cmd',
        'Safety/E-Stop',
      ]);

      await cubit.close();
      await seeded.close();
    });

    test('a pin whose title holds a slash stays pinned once, across a '
        'reload', () async {
      const auxIo = PinnedRowKey(['System Info', 'Auxiliary I/O']);
      final cubit = build();
      await cubit.pin(auxIo);
      // The preferences write comes back through the resync.
      await pumpEventQueue();
      expect(cubit.isPinned(auxIo), isTrue);

      await cubit.pin(auxIo);
      await pumpEventQueue();
      expect(repo.stored.pinnedItemKeys['Shapeoko'], [
        'System Info/Auxiliary I/O',
      ]);
      await cubit.close();

      final reloaded = await seededPrefs(repo.stored);
      final again = build(preferencesCubit: reloaded);
      expect(again.isPinned(auxIo), isTrue);
      await again.unpin(auxIo);
      expect(again.state.pinnedKeys, isEmpty);
      await again.close();
      await reloaded.close();
    });

    test('publishes pinned HAL names to the provider for the poll', () async {
      final provider = PinnedHalNamesProvider();
      final cubit = PinnedStatusItemsCubit(
        preferencesCubit: prefs,
        halNamesProvider: provider,
        profileRepository: profiles,
      );

      // A HAL pin and a curated pin: only the HAL pin reaches the provider,
      // so the bridge samples just it (§spec:live-introspection).
      await cubit.pin(_k('Pins & Signals/joint/0/pos-fb'));
      await cubit.pin(_k('Realtime Status/Position/X'));
      expect(provider.names, ['joint.0.pos-fb']);

      // Unpinning the HAL pin clears it from the sampled set.
      await cubit.unpin(_k('Pins & Signals/joint/0/pos-fb'));
      expect(provider.names, isEmpty);

      await cubit.close();
    });
  });
}
