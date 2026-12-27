import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:collection/collection.dart' show ListEquality;
import 'package:equatable/equatable.dart';
import 'package:injectable/injectable.dart';
import 'package:rove_domain/rove_domain.dart';

import '../models/pinned_item_key.dart';
import 'app_preferences_cubit.dart';

/// State for [PinnedStatusItemsCubit]: the active controller profile and the
/// ordered pin keys persisted for it.
class PinnedStatusItemsState extends Equatable {
  /// Active controller-profile name, or null when no profile is active.
  final String? profileName;

  /// Ordered pin keys for [profileName] (the operator's manual
  /// arrangement). Empty when no profile is active or nothing is pinned.
  final List<PinnedItemKey> pinnedKeys;

  const PinnedStatusItemsState({this.profileName, this.pinnedKeys = const []});

  @override
  List<Object?> get props => [profileName, pinnedKeys];
}

/// Owns the operator's pinned Status items (§spec:pinned-status-items): the
/// ordered [PinnedItemKey]s of the active profile, pin/unpin/reorder, and the
/// HAL names the display-rate poll samples. Pin keys persist per controller
/// profile via [AppPreferencesCubit]; the Status view maps its rows onto
/// keys and resolves them (`rove_presentation`). The active
/// profile is read from [ProfileRepository], its owner, whenever it or the
/// preferences change, so the pinned set and the HAL names the bridge
/// samples follow a profile switch whether or not the Status panel is built
/// (§spec:derived-state).
@lazySingleton
class PinnedStatusItemsCubit extends Cubit<PinnedStatusItemsState> {
  final AppPreferencesCubit _preferencesCubit;
  final PinnedHalNamesProvider _halNamesProvider;
  final ProfileRepository _profileRepository;
  late final StreamSubscription<AppPreferences> _prefsSub;
  late final StreamSubscription<MachineProfile?> _profileSub;

  PinnedStatusItemsCubit({
    required AppPreferencesCubit preferencesCubit,
    required PinnedHalNamesProvider halNamesProvider,
    required ProfileRepository profileRepository,
  }) : _preferencesCubit = preferencesCubit,
       _halNamesProvider = halNamesProvider,
       _profileRepository = profileRepository,
       super(const PinnedStatusItemsState()) {
    _prefsSub = _preferencesCubit.stream.listen((_) => _resync());
    _profileSub = _profileRepository.activeProfileStream.listen(
      (_) => _resync(),
    );
    _resync();
    // Publish the initial HAL-name set so a poll before the first pin
    // change still samples the persisted set (onChange covers every later
    // change).
    _halNamesProvider.names = halNamesOf(state.pinnedKeys);
  }

  /// Push the pinned HAL node names down to the display-rate status poll
  /// after every state change (§spec:live-introspection, Full-rate value
  /// sampling), so the bridge always samples the operator's current set.
  @override
  void onChange(Change<PinnedStatusItemsState> change) {
    super.onChange(change);
    _halNamesProvider.names = halNamesOf(change.nextState.pinnedKeys);
  }

  /// The pinned HAL node names among [keys], in pinned order. Curated
  /// coordinate / safety / performance pins are not HAL-backed and are
  /// excluded; the bridge samples only these.
  static List<String> halNamesOf(List<PinnedItemKey> keys) => [
    for (final key in keys)
      if (key case PinnedHalKey(:final halName)) halName,
  ];

  /// Re-read the active profile and its pins. Pins are machine-specific,
  /// so the region reflects only the active profile's set.
  void _resync() {
    if (isClosed) return;
    final profileName = _profileRepository.activeProfile?.name;
    final keys = _keysFor(profileName);
    if (profileName == state.profileName &&
        const ListEquality<PinnedItemKey>().equals(keys, state.pinnedKeys)) {
      return;
    }
    emit(PinnedStatusItemsState(profileName: profileName, pinnedKeys: keys));
  }

  /// The saved pins of [profileName], parsed from their stored form.
  List<PinnedItemKey> _keysFor(String? profileName) {
    if (profileName == null) return const [];
    return [
      for (final stored
          in _preferencesCubit.state.pinnedItemKeys[profileName] ??
              const <String>[])
        PinnedItemKey.parse(stored),
    ];
  }

  /// Whether [key] is currently pinned for the active profile.
  // ignore: prefer_void_public_cubit_methods
  bool isPinned(PinnedItemKey key) => state.pinnedKeys.contains(key);

  /// Pin [key] (idempotent) and persist the updated order.
  Future<void> pin(PinnedItemKey key) async {
    if (state.profileName == null || state.pinnedKeys.contains(key)) return;
    // Hold the key as a saved pin reloads it, so the pinned row reads the
    // same before and after a restart.
    await _persist([...state.pinnedKeys, PinnedItemKey.parse(key.stored)]);
  }

  /// Unpin [key] and persist the removal.
  Future<void> unpin(PinnedItemKey key) async {
    if (state.profileName == null || !state.pinnedKeys.contains(key)) return;
    await _persist(state.pinnedKeys.where((k) => k != key).toList());
  }

  /// Reorder the pinned list, moving the entry at [oldIndex] to [newIndex]
  /// and persist the order. Uses Flutter `onReorderItem` semantics, where
  /// [newIndex] is the destination index after the moved item is removed
  /// (no manual adjustment).
  Future<void> reorder(int oldIndex, int newIndex) async {
    if (state.profileName == null) return;
    final keys = [...state.pinnedKeys];
    if (oldIndex < 0 || oldIndex >= keys.length) return;
    final moved = keys.removeAt(oldIndex);
    keys.insert(newIndex.clamp(0, keys.length), moved);
    await _persist(keys);
  }

  Future<void> _persist(List<PinnedItemKey> keys) async {
    final profile = state.profileName;
    if (profile == null) return;
    emit(PinnedStatusItemsState(profileName: profile, pinnedKeys: keys));
    final map = Map<String, List<String>>.from(
      _preferencesCubit.state.pinnedItemKeys,
    )..[profile] = [for (final key in keys) key.stored];
    await _preferencesCubit.setPinnedItemKeys(map);
  }

  @override
  Future<void> close() {
    _prefsSub.cancel();
    _profileSub.cancel();
    return super.close();
  }
}
