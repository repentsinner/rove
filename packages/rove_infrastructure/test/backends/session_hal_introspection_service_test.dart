import 'dart:async';

import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:cnc_machine_domain/testing.dart';
import 'package:rove_infrastructure/src/backends/controller_backend_drivers.dart';
import 'package:rove_infrastructure/src/backends/link_session_holder.dart';
import 'package:rove_infrastructure/src/backends/session_hal_introspection_service.dart';
import 'package:rove_infrastructure/testing.dart';
import 'package:test/test.dart';

class _FakeDelegate implements HalIntrospectionService {
  _FakeDelegate(this.nodes);
  final List<IntrospectionNode> nodes;
  int calls = 0;

  @override
  bool get canEnumerate => true;

  @override
  Future<List<IntrospectionNode>> enumerate() async {
    calls++;
    return nodes;
  }
}

CncConnected _connected(ControllerBackend backend) => CncConnected(
  url: 'ws://x',
  machineStatus: MachineStatus.idle,
  backend: backend,
);

IntrospectionNode _node(String name) => IntrospectionNode(
  name: name,
  kind: IntrospectionKind.pin,
  type: IntrospectionType.bit,
  direction: IntrospectionDirection.in_,
  value: '0',
);

void main() {
  group('SessionHalIntrospectionService', () {
    late FakeConnectionStateProvider connection;
    late _FakeDelegate grbl;
    late _FakeDelegate linux;
    late LinkSessionHolder sessions;
    late SessionHalIntrospectionService service;

    setUp(() {
      connection = FakeConnectionStateProvider();
      grbl = _FakeDelegate([_node('limit.x')]);
      linux = _FakeDelegate([_node('joint.0.pos-fb')]);
      sessions = LinkFollowingSessionHolder(
        drivers: ControllerBackendDrivers([
          StubControllerBackendDriver(
            ControllerBackend.grblHal,
            introspection: grbl,
          ),
          StubControllerBackendDriver(
            ControllerBackend.linuxCnc,
            introspection: linux,
          ),
        ]),
        link: () => connection,
      );
      service = SessionHalIntrospectionService(sessions: sessions);
    });

    tearDown(() async {
      await connection.close();
    });

    // @spec §spec:derived-state — a component reads a fact it does not own
    // from its owner, so one built after the link opened finds its session.
    test(
      'asks the session of a link that opened before it was built',
      () async {
        connection.emit(_connected(ControllerBackend.linuxCnc));
        await pumpEventQueue();
        final late = SessionHalIntrospectionService(sessions: sessions);

        expect(late.canEnumerate, isTrue);
        expect((await late.enumerate()).single.name, 'joint.0.pos-fb');
      },
    );

    test('cannot enumerate while disconnected', () {
      expect(service.canEnumerate, isFalse);
    });

    test('asks the grblHAL session when grblHAL is connected', () async {
      connection.emit(_connected(ControllerBackend.grblHal));
      await Future<void>.delayed(Duration.zero);

      expect(service.canEnumerate, isTrue);
      final nodes = await service.enumerate();
      expect(grbl.calls, 1);
      expect(linux.calls, 0);
      expect(nodes.single.name, 'limit.x');
    });

    test('asks the LinuxCNC session when LinuxCNC is connected', () async {
      connection.emit(_connected(ControllerBackend.linuxCnc));
      await Future<void>.delayed(Duration.zero);

      final nodes = await service.enumerate();
      expect(linux.calls, 1);
      expect(grbl.calls, 0);
      expect(nodes.single.name, 'joint.0.pos-fb');
    });

    test('cannot enumerate after disconnect', () async {
      connection.emit(_connected(ControllerBackend.grblHal));
      await Future<void>.delayed(Duration.zero);
      connection.emit(const CncDisconnected());
      await Future<void>.delayed(Duration.zero);

      expect(service.canEnumerate, isFalse);
    });
  });
}
