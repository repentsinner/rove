import 'package:tech_vis_thermion/tech_vis_thermion.dart';
import 'package:test/test.dart';
import 'package:thermion_dart/thermion_dart.dart' show MaterialInstance;

/// An instance that logs its destruction.
class _LoggingInstance implements MaterialInstance<dynamic> {
  _LoggingInstance(this.name, this.log);

  final String name;
  final List<String> log;

  @override
  Future<void> destroy() async => log.add('destroy $name');

  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

void main() {
  /// @spec §spec:frame-budget — the renderer releases what it creates
  group('MaterialInstanceTracker', () {
    late List<String> log;
    late MaterialInstanceTracker tracker;
    late _LoggingInstance gcode;
    late _LoggingInstance machine;

    setUp(() {
      log = [];
      tracker = MaterialInstanceTracker('test');
      gcode = _LoggingInstance('gcode', log);
      machine = _LoggingInstance('machine', log);
      tracker
        ..add('gcode', gcode)
        ..add('machine', machine);
    });

    test('destroying a category destroys only its instances', () async {
      final destroyed = await tracker.destroyCategory('gcode');

      expect(destroyed, [gcode]);
      expect(log, ['destroy gcode']);
      expect(tracker.isLive(gcode), false);
      expect(tracker.inCategory('gcode'), isEmpty);
      expect(tracker.isLive(machine), true);
    });

    test('an instance stops being live before it is destroyed', () async {
      final liveWhenDestroyed = <bool>[];
      late final _WatchingInstance watched;
      watched = _WatchingInstance(
        () => liveWhenDestroyed.add(tracker.isLive(watched)),
      );
      tracker.add('watched', watched);

      await tracker.destroyCategory('watched');

      expect(liveWhenDestroyed, [false]);
    });

    test('a detached category is kept for destroyAll', () async {
      final detached = tracker.detachCategory('gcode');

      expect(detached, [gcode]);
      expect(log, isEmpty);
      expect(tracker.isLive(gcode), false);

      await tracker.destroyAll();

      expect(log, unorderedEquals(['destroy gcode', 'destroy machine']));
      expect(tracker.all, isEmpty);
    });

    test('a failed destroy is logged and the rest still go', () async {
      tracker.add('gcode', _FailingInstance());

      await tracker.destroyAll();

      expect(log, unorderedEquals(['destroy gcode', 'destroy machine']));
    });
  });
}

/// An instance that runs [onDestroy] when destroyed.
class _WatchingInstance implements MaterialInstance<dynamic> {
  _WatchingInstance(this.onDestroy);

  final void Function() onDestroy;

  @override
  Future<void> destroy() async => onDestroy();

  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

/// An instance whose destruction throws.
class _FailingInstance implements MaterialInstance<dynamic> {
  @override
  Future<void> destroy() async => throw Exception('native failure');

  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}
