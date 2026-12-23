import 'dart:async';

import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:test/test.dart';

/// Minimal stub implementing PendantInputService for testability.
class _StubPendantInputService implements PendantInputService {
  final _controller = StreamController<PendantInputEvent>.broadcast();
  var _status = PendantConnectionStatus.disconnected;

  @override
  Stream<PendantInputEvent> get inputEvents => _controller.stream;

  @override
  PendantConnectionStatus get connectionStatus => _status;

  @override
  Stream<PendantConnectionStatus> get connectionStatusStream =>
      Stream.value(_status);

  void emitEvent(PendantInputEvent event) => _controller.add(event);
  void setStatus(PendantConnectionStatus s) => _status = s;

  @override
  Future<void> connect() async => _status = PendantConnectionStatus.connected;

  @override
  Future<void> disconnect() async =>
      _status = PendantConnectionStatus.disconnected;

  void dispose() => _controller.close();
}

/// Minimal stub implementing PendantDisplayService for testability.
class _StubPendantDisplayService implements PendantDisplayService {
  PendantDisplayData? lastUpdate;

  @override
  void updateDisplay(PendantDisplayData data) => lastUpdate = data;

  @override
  void resetDisplay() => lastUpdate = null;
}

void main() {
  group('PendantInputService', () {
    late _StubPendantInputService service;

    setUp(() {
      service = _StubPendantInputService();
    });

    tearDown(() {
      service.dispose();
    });

    test('emits input events on stream', () async {
      const event = PendantInputEvent(
        button: PendantButtonAction.startPause,
        axis: PendantJogAxis.off,
        jogRate: PendantJogRate(stepSizeInches: 0.001, continuousPercent: 2),
        jogDelta: 0,
      );

      final future = service.inputEvents.first;
      service.emitEvent(event);
      expect(await future, equals(event));
    });

    test('reports connection status', () async {
      expect(service.connectionStatus, PendantConnectionStatus.disconnected);
      await service.connect();
      expect(service.connectionStatus, PendantConnectionStatus.connected);
      await service.disconnect();
      expect(service.connectionStatus, PendantConnectionStatus.disconnected);
    });
  });

  group('PendantDisplayService', () {
    late _StubPendantDisplayService service;

    setUp(() {
      service = _StubPendantDisplayService();
    });

    test('accepts display updates', () {
      const data = PendantDisplayData(
        xCoordinate: 10.5,
        yCoordinate: -3.2,
        zCoordinate: 0.0,
        feedRate: 1500,
        spindleSpeed: 24000,
        coordinateSpace: PendantCoordinateSpace.workpiece,
      );
      service.updateDisplay(data);
      expect(service.lastUpdate, equals(data));
    });

    test('resetDisplay clears state', () {
      const data = PendantDisplayData(
        xCoordinate: 1,
        yCoordinate: 2,
        zCoordinate: 3,
        feedRate: 100,
        spindleSpeed: 200,
      );
      service.updateDisplay(data);
      service.resetDisplay();
      expect(service.lastUpdate, isNull);
    });
  });
}
