import 'dart:async';

import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:cnc_machine_domain/testing.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_application/testing.dart';
import 'package:test/test.dart';

class _MockMachineMessageDistributor extends Mock
    implements MachineMessageDistributor {}

class _MockBuildInfoCacheRepository extends Mock
    implements BuildInfoCacheRepository {}

const _first = 'ws://first.test';
const _second = 'ws://second.test';

/// The controller identity, the link it answers on, and the build info it
/// answered there.
typedef _Inputs = ({
  String? controller,
  int link,
  List<Map<String, String>> answers,
});

/// @spec §spec:memoized-derivations — the controller build info is keyed
/// by the controller identity.
void main() {
  late _MockMachineMessageDistributor distributor;
  late _MockBuildInfoCacheRepository cache;
  final cubits = <MachineSystemInfoCubit>[];
  final links = <MachineSystemInfoCubit, FakeConnectionStateProvider>{};

  CncConnected connected(String url) => CncConnected(
    url: url,
    machineStatus: .idle,
    backend: ControllerBackend.grblHal,
  );

  setUpAll(() {
    registerFallbackValue(
      const CachedBuildInfo(
        controllerUrl: '',
        plugins: {},
        systemInfo: {},
        cachedAt: '',
      ),
    );
  });

  setUp(() {
    distributor = _MockMachineMessageDistributor();
    cache = _MockBuildInfoCacheRepository();
    when(
      () => distributor.systemInfoUpdates,
    ).thenAnswer((_) => const Stream.empty());
    when(
      () => distributor.firmwareWelcomeUpdates,
    ).thenAnswer((_) => const Stream.empty());
    when(
      () => distributor.pluginsDetectedUpdates,
    ).thenAnswer((_) => const Stream.empty());
    when(() => cache.save(any())).thenAnswer((_) async {});
  });

  tearDown(() async {
    await Future.wait([for (final c in cubits) c.close()]);
    await Future.wait([for (final link in links.values) link.close()]);
    cubits.clear();
    links.clear();
  });

  /// Builds a cubit on a closed link of its own, read back from [links].
  MachineSystemInfoCubit build({bool cached = false}) {
    final link = FakeConnectionStateProvider();
    final cubit = MachineSystemInfoCubit(
      distributor,
      buildInfoCache: cached ? cache : null,
      link: link,
    );
    cubits.add(cubit);
    links[cubit] = link;
    return cubit;
  }

  test('a second controller does not show the build info of the '
      'first', () async {
    final cubit = build();
    final link = links[cubit]!..emit(connected(_first));
    cubit.updateSystemInfoData({'Board': 'First board'});

    link
      ..emit(const CncDisconnected())
      ..emit(connected(_second));

    expect(cubit.state, const MachineSystemInfoInitial());
    cubit.updateSystemInfoData({'Firmware': 'Second firmware'});
    expect((cubit.state as MachineSystemInfoUpdated).systemInfo, {
      'Firmware': 'Second firmware',
    });
  });

  test('a cache load for a controller no longer on the link is '
      'discarded', () async {
    final firstLoad = Completer<CachedBuildInfo?>();
    when(() => cache.load(_first)).thenAnswer((_) => firstLoad.future);
    when(() => cache.load(_second)).thenAnswer((_) async => null);
    final cubit = build(cached: true);

    links[cubit]!
      ..emit(connected(_first))
      ..emit(const CncDisconnected())
      ..emit(connected(_second));
    firstLoad.complete(
      const CachedBuildInfo(
        controllerUrl: _first,
        plugins: {'First plugin': 'v1'},
        systemInfo: {'Board': 'First board'},
        cachedAt: '2026-01-01T00:00:00Z',
      ),
    );
    await pumpEventQueue();

    expect(cubit.state, const MachineSystemInfoInitial());
  });

  test('the build info matches a fresh cubit given the same link', () {
    final cubit = build();
    const none = (controller: null, link: 0, answers: <Map<String, String>>[]);
    _Inputs applied = none;
    var answerCount = 0;

    MachineSystemInfoState deliver(
      MachineSystemInfoCubit target,
      _Inputs from,
      _Inputs to,
    ) {
      final controller = to.controller;
      final link = links[target]!;
      // The link carries the controller identity: another controller is
      // reached over another link, which passes through disconnected.
      if (from.controller != null &&
          (controller != from.controller || from.link != to.link)) {
        link.emit(const CncDisconnected());
      }
      // The link reports its address again on every connection state.
      if (controller != null) link.emit(connected(controller));
      final known = from.controller == controller && from.link == to.link
          ? from.answers.length
          : 0;
      for (final answer in to.answers.skip(known)) {
        target.updateSystemInfoData(answer);
      }
      return target.state;
    }

    checkMemoEquivalence<_Inputs, MachineSystemInfoState>(
      seed: 17,
      initial: applied,
      inputs: [
        MemoInput<_Inputs, String?>(
          'controller identity',
          draw: (r) => r.nextBool() ? _first : _second,
          write: (s, v) => (
            controller: v,
            link: s.link,
            answers: v == s.controller ? s.answers : const [],
          ),
          absent: (value: null),
        ),
        MemoInput<_Inputs, Map<String, String>>(
          'build info answer',
          draw: (r) => {'Key ${r.nextInt(3)}': 'Answer ${answerCount++}'},
          write: (s, v) => s.controller == null
              ? s
              : (
                  controller: s.controller,
                  link: s.link,
                  answers: [...s.answers, v],
                ),
        ),
      ],
      link: MemoLink(
        disconnect: (s) => (controller: null, link: s.link, answers: const []),
        reconnect: (s, r) => (
          controller: r.nextBool() ? _first : _second,
          link: s.link + 1,
          answers: const [],
        ),
      ),
      memo: (s) {
        final state = deliver(cubit, applied, s);
        applied = s;
        return state;
      },
      fresh: (s) => deliver(build(), none, s),
    );
  });
}
