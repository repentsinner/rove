import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:test/test.dart';

/// One point of the phase function's input space.
typedef _PhaseFacts = ({
  CncConnectionState connection,
  bool initializationComplete,
  bool machineStateKnown,
  bool readinessTimeoutElapsed,
  SystemPhase current,
});

const String _url = 'ws://test';

/// A connection with the link open.
const CncConnectionState _connected = CncConnected(
  url: _url,
  machineStatus: MachineStatus.idle,
  backend: ControllerBackend.grblHal,
);

/// Every step of a handshake in progress.
const List<CncConnectionState> _handshaking = [
  CncTcpConnecting(url: _url),
  CncProbing(url: _url),
  CncVerifyingAccess(url: _url),
];

/// Every way the link is closed: never opened, closed by request, lost,
/// and failed for each reason.
final List<CncConnectionState> _closed = [
  const CncDisconnected(),
  const CncDisconnected(reason: 'lost'),
  for (final reason in ConnectionErrorReason.values)
    CncConnectionError(reason: reason, url: _url),
];

/// One instance of every connection state the sealed type allows, and
/// more than one where a field could matter.
final List<CncConnectionState> _connections = [
  ..._closed,
  ..._handshaking,
  _connected,
];

const List<bool> _booleans = [false, true];

/// Every combination of the phase function's inputs.
Iterable<_PhaseFacts> _everyPhaseInput() sync* {
  for (final connection in _connections) {
    for (final initializationComplete in _booleans) {
      for (final machineStateKnown in _booleans) {
        for (final readinessTimeoutElapsed in _booleans) {
          for (final current in SystemPhase.values) {
            yield (
              connection: connection,
              initializationComplete: initializationComplete,
              machineStateKnown: machineStateKnown,
              readinessTimeoutElapsed: readinessTimeoutElapsed,
              current: current,
            );
          }
        }
      }
    }
  }
}

SystemPhase _phase(_PhaseFacts facts) => SystemLifecyclePolicy.phase(
  connection: facts.connection,
  initializationComplete: facts.initializationComplete,
  machineStateKnown: facts.machineStateKnown,
  readinessTimeoutElapsed: facts.readinessTimeoutElapsed,
  current: facts.current,
);

/// The phase changes §spec:system-lifecycle allows, self-transitions
/// included. The one it rules out is operational back to initializing:
/// a connection that became operational stays so until its link closes.
const Map<SystemPhase, Set<SystemPhase>> _allowedTransitions = {
  SystemPhase.disconnected: {
    SystemPhase.disconnected,
    SystemPhase.connecting,
    SystemPhase.initializing,
    SystemPhase.operational,
  },
  SystemPhase.connecting: {
    SystemPhase.disconnected,
    SystemPhase.connecting,
    SystemPhase.initializing,
    SystemPhase.operational,
  },
  SystemPhase.initializing: {
    SystemPhase.disconnected,
    SystemPhase.connecting,
    SystemPhase.initializing,
    SystemPhase.operational,
  },
  SystemPhase.operational: {
    SystemPhase.disconnected,
    SystemPhase.connecting,
    SystemPhase.operational,
  },
};

const Duration _threshold = Duration(milliseconds: 250);
const Duration _insideThreshold = Duration(milliseconds: 249);
const Duration _pastThreshold = Duration(milliseconds: 251);
const Duration _longGap = Duration(hours: 1);

/// Gaps on each side of the threshold, and at it.
const List<Duration> _gaps = [
  Duration.zero,
  _insideThreshold,
  _threshold,
  _pastThreshold,
  _longGap,
];

/// @spec §spec:derived-state — the phase and transport staleness are
/// pure functions of facts, checked over their whole input space against
/// the link-boundary invariants.
void main() {
  group('phase, over every input', () {
    test('covers the whole input space', () {
      const booleanInputs = 3;
      expect(
        _everyPhaseInput().length,
        _connections.length * (1 << booleanInputs) * SystemPhase.values.length,
      );
    });

    test('a link that is not connected is never initializing or '
        'operational', () {
      for (final facts in _everyPhaseInput()) {
        if (facts.connection is CncConnected) continue;
        expect(
          _phase(facts),
          anyOf(SystemPhase.disconnected, SystemPhase.connecting),
          reason: '$facts',
        );
      }
    });

    test('a closed or failed link is disconnected, whatever came before', () {
      for (final facts in _everyPhaseInput()) {
        if (!_closed.contains(facts.connection)) continue;
        expect(_phase(facts), SystemPhase.disconnected, reason: '$facts');
      }
    });

    test('a handshake is connecting, whatever came before', () {
      for (final facts in _everyPhaseInput()) {
        if (!_handshaking.contains(facts.connection)) continue;
        expect(_phase(facts), SystemPhase.connecting, reason: '$facts');
      }
    });

    test('a connected link is initializing or operational', () {
      for (final facts in _everyPhaseInput()) {
        if (facts.connection is! CncConnected) continue;
        expect(
          _phase(facts),
          anyOf(SystemPhase.initializing, SystemPhase.operational),
          reason: '$facts',
        );
      }
    });

    test('a connected link never leaves operational', () {
      for (final facts in _everyPhaseInput()) {
        if (facts.connection is! CncConnected) continue;
        if (facts.current != SystemPhase.operational) continue;
        expect(_phase(facts), SystemPhase.operational, reason: '$facts');
      }
    });

    test('completed initialization is operational on a connected link', () {
      for (final facts in _everyPhaseInput()) {
        if (facts.connection is! CncConnected) continue;
        if (!facts.initializationComplete) continue;
        expect(_phase(facts), SystemPhase.operational, reason: '$facts');
      }
    });

    test('a known machine state is operational on a connected link, '
        'initialized or not', () {
      for (final facts in _everyPhaseInput()) {
        if (facts.connection is! CncConnected) continue;
        if (!facts.machineStateKnown) continue;
        expect(_phase(facts), SystemPhase.operational, reason: '$facts');
      }
    });

    test('with no machine state and no completed initialization, a '
        'connected link becomes operational only at the readiness '
        'timeout', () {
      for (final facts in _everyPhaseInput()) {
        if (facts.connection is! CncConnected) continue;
        if (facts.machineStateKnown ||
            facts.initializationComplete ||
            facts.current == SystemPhase.operational) {
          continue;
        }
        expect(
          _phase(facts),
          facts.readinessTimeoutElapsed
              ? SystemPhase.operational
              : SystemPhase.initializing,
          reason: '$facts',
        );
      }
    });

    test('never yields a transition the lifecycle rules out', () {
      for (final facts in _everyPhaseInput()) {
        expect(
          _allowedTransitions[facts.current],
          contains(_phase(facts)),
          reason: '$facts',
        );
      }
    });

    test('the transition table names every phase', () {
      expect(_allowedTransitions.keys, unorderedEquals(SystemPhase.values));
    });

    test('is stable: applying it to its own result changes nothing', () {
      for (final facts in _everyPhaseInput()) {
        final next = _phase(facts);
        expect(
          _phase((
            connection: facts.connection,
            initializationComplete: facts.initializationComplete,
            machineStateKnown: facts.machineStateKnown,
            readinessTimeoutElapsed: facts.readinessTimeoutElapsed,
            current: next,
          )),
          next,
          reason: '$facts',
        );
      }
    });
  });

  group('capabilities, over every reported capability', () {
    const dependent = {
      MachineCapability.canRunProgram,
      MachineCapability.canJog,
    };

    Set<MachineCapability> capabilities(
      Set<MachineCapability> reported, {
      required bool owed,
    }) => SystemLifecyclePolicy.capabilities(
      reported: reported,
      configurationOwed: owed,
    );

    Set<MachineCapability> withheld(
      Set<MachineCapability> reported, {
      required bool owed,
    }) => SystemLifecyclePolicy.withheld(
      reported: reported,
      configurationOwed: owed,
    );

    final all = MachineCapability.values.toSet();

    test('with nothing owed, every reported set passes through and '
        'nothing is withheld', () {
      for (final capability in MachineCapability.values) {
        expect(capabilities({capability}, owed: false), {capability});
        expect(withheld({capability}, owed: false), isEmpty);
      }
      expect(capabilities(all, owed: false), all);
    });

    test('while the configuration is owed, running a program and jogging '
        'are the capabilities withheld', () {
      expect(SystemLifecyclePolicy.configurationDependent, dependent);
      for (final capability in MachineCapability.values) {
        final isDependent = dependent.contains(capability);
        expect(
          capabilities({capability}, owed: true),
          isDependent ? isEmpty : {capability},
          reason: '$capability',
        );
        expect(
          withheld({capability}, owed: true),
          isDependent ? {capability} : isEmpty,
          reason: '$capability',
        );
      }
      expect(capabilities(all, owed: true), all.difference(dependent));
    });

    test('what is granted and what is withheld together are what was '
        'reported', () {
      for (final owed in _booleans) {
        for (final reported in [const <MachineCapability>{}, dependent, all]) {
          expect(
            capabilities(
              reported,
              owed: owed,
            ).union(withheld(reported, owed: owed)),
            reported,
          );
        }
      }
    });
  });

  group('isTransportStale, over every phase and gap', () {
    bool stale(SystemPhase phase, Duration gap) =>
        SystemLifecyclePolicy.isTransportStale(
          phase: phase,
          sinceLastReport: gap,
          threshold: _threshold,
        );

    test('is false outside operational, however long the gap', () {
      for (final phase in SystemPhase.values) {
        if (phase == SystemPhase.operational) continue;
        for (final gap in _gaps) {
          expect(stale(phase, gap), isFalse, reason: '$phase after $gap');
        }
      }
    });

    test('is false while operational and inside the threshold', () {
      expect(stale(SystemPhase.operational, Duration.zero), isFalse);
      expect(stale(SystemPhase.operational, _insideThreshold), isFalse);
    });

    test('is true while operational from the threshold on', () {
      expect(stale(SystemPhase.operational, _threshold), isTrue);
      expect(stale(SystemPhase.operational, _pastThreshold), isTrue);
      expect(stale(SystemPhase.operational, _longGap), isTrue);
    });

    test('a link that is not connected is never stale', () {
      for (final facts in _everyPhaseInput()) {
        if (facts.connection is CncConnected) continue;
        for (final gap in _gaps) {
          expect(stale(_phase(facts), gap), isFalse, reason: '$facts, $gap');
        }
      }
    });
  });
}
