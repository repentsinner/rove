import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_infrastructure/src/repositories/profile_repository_impl.dart';

/// A settings store whose writes the test completes, so two writes can be
/// held open at once.
class _HeldStore implements ProfileSettingsStore {
  /// The last contents a write completed with.
  String? stored;

  /// Whether a write waits for [release] before it completes.
  bool hold = false;

  /// Writes waiting for [release], in the order they began.
  final List<(String, Completer<void>)> _pending = [];

  int get pendingWrites => _pending.length;

  @override
  Future<String?> read() async => stored;

  @override
  Future<void> write(String contents) {
    if (!hold) {
      stored = contents;
      return Future.value();
    }
    final done = Completer<void>();
    _pending.add((contents, done));
    return done.future;
  }

  /// Completes the oldest waiting write, or fails it when [fail] is set.
  Future<void> release({bool fail = false}) async {
    final (contents, done) = _pending.removeAt(0);
    if (fail) {
      done.completeError(Exception('Store refused the write'));
    } else {
      stored = contents;
      done.complete();
    }
    await pumpEventQueue();
  }

  /// The profiles in the stored settings, by name.
  Map<String, Map<String, dynamic>> storedProfiles() {
    final settings = json.decode(stored!) as Map<String, dynamic>;
    final profiles = settings['profiles'] as Map<String, dynamic>;
    return {
      for (final value in profiles.values.cast<Map<String, dynamic>>())
        value['name'] as String: value,
    };
  }

  String storedActiveProfileId() =>
      (json.decode(stored!) as Map<String, dynamic>)['activeProfileId']
          as String;
}

/// The repository serialises its writes, so overlapping writes each build
/// on the one before (§spec:derived-state).
void main() {
  late _HeldStore store;
  late ProfileRepositoryImpl repository;
  late MachineProfile shop;
  late MachineProfile garage;

  setUp(() async {
    store = _HeldStore();
    repository = ProfileRepositoryImpl(store: store);
    shop = await repository.createProfile(
      name: 'Shop',
      controllerAddress: 'controller.invalid',
    );
    garage = await repository.createProfile(
      name: 'Garage',
      controllerAddress: 'controller.invalid',
    );
  });

  tearDown(() => repository.dispose());

  test('an edit that overlaps a profile switch keeps both', () async {
    store.hold = true;
    final emitted = <MachineProfile?>[];
    final sub = repository.activeProfileStream.listen(emitted.add);

    final switched = repository.setActiveProfile(garage.id);
    final edited = repository.updateProfile(
      shop.id,
      (profile) => profile.copyWith(clearanceHeightOffset: 7),
    );
    await pumpEventQueue();
    while (store.pendingWrites > 0) {
      await store.release();
    }
    await Future.wait([switched, edited]);
    await pumpEventQueue();

    expect(repository.activeProfile?.id, garage.id);
    expect(
      repository.profiles
          .firstWhere((p) => p.id == shop.id)
          .clearanceHeightOffset,
      7,
    );
    expect(store.storedActiveProfileId(), garage.id);
    expect(store.storedProfiles()['Shop']?['clearanceHeightOffset'], 7);
    expect(emitted.last?.id, garage.id);
    await sub.cancel();
  });

  test('two overlapping edits to different fields both survive', () async {
    store.hold = true;
    final emitted = <List<MachineProfile>>[];
    final sub = repository.profilesStream.listen(emitted.add);

    final backend = repository.updateProfile(
      shop.id,
      (profile) =>
          profile.copyWith(detectedBackend: ControllerBackend.linuxCnc),
    );
    final clearance = repository.updateProfile(
      shop.id,
      (profile) => profile.copyWith(clearanceHeightOffset: 7),
    );
    await pumpEventQueue();
    // The second write waits for the first, so only one is open.
    expect(store.pendingWrites, 1);
    while (store.pendingWrites > 0) {
      await store.release();
    }
    await Future.wait([backend, clearance]);
    await pumpEventQueue();

    final held = repository.profiles.firstWhere((p) => p.id == shop.id);
    expect(held.detectedBackend, ControllerBackend.linuxCnc);
    expect(held.clearanceHeightOffset, 7);
    final last = emitted.last.firstWhere((p) => p.id == shop.id);
    expect(last.detectedBackend, ControllerBackend.linuxCnc);
    expect(last.clearanceHeightOffset, 7);
    final stored = store.storedProfiles()['Shop']!;
    expect(stored['detectedBackend'], isNotNull);
    expect(stored['clearanceHeightOffset'], 7);
    await sub.cancel();
  });

  test('a refused save leaves its change out and the next write runs on '
      'what is held', () async {
    store.hold = true;

    final refused = repository.updateProfile(
      shop.id,
      (profile) => profile.copyWith(clearanceHeightOffset: 7),
    );
    final next = repository.updateProfile(
      shop.id,
      (profile) => profile.copyWith(name: 'Workshop'),
    );
    await pumpEventQueue();
    await store.release(fail: true);
    await expectLater(refused, throwsException);
    await store.release();
    await next;

    final held = repository.profiles.firstWhere((p) => p.id == shop.id);
    expect(held.name, 'Workshop');
    expect(held.clearanceHeightOffset, shop.clearanceHeightOffset);
    final stored = store.storedProfiles();
    expect(stored.keys, containsAll(['Workshop', 'Garage']));
    expect(
      stored['Workshop']?['clearanceHeightOffset'],
      shop.clearanceHeightOffset,
    );
  });

  test('an edit that throws leaves the profiles as they were', () async {
    await expectLater(
      repository.updateProfile(shop.id, (_) => throw Exception('refused')),
      throwsException,
    );

    expect(repository.profiles.firstWhere((p) => p.id == shop.id), shop);
  });
}
