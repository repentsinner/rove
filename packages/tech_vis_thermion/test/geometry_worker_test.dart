import 'dart:isolate';
import 'dart:typed_data';

import 'package:tech_lines/tech_lines.dart';
import 'package:tech_vis/tech_vis.dart';
import 'package:tech_vis_renderer/tech_vis_renderer.dart';
import 'package:tech_vis_thermion/tech_vis_thermion.dart';
import 'package:test/test.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

// Exercises the geometry worker with a neutral program. The CNC suite in
// rove_rendering builds G-code toolpaths through it.

const _key = 'lines';

/// A program of [count] unit lines along X, prepared as their starts.
final class _Program implements LineProgram<List<double>, double> {
  const _Program(this.count);

  final int count;

  @override
  List<double> prepare() => [for (var i = 0; i < count; i++) i.toDouble()];

  /// Lines at the prepared starts, [brightness] their gray level.
  @override
  List<LinePrimitive> build(List<double> prepared, double brightness) => [
    for (final x in prepared)
      LinePrimitive(
        start: vm.Vector3(x, 0, 0),
        end: vm.Vector3(x + 1, 0, 0),
        widthPixels: 1,
        key: brightness,
      ),
  ];

  @override
  bool operator ==(Object other) => other is _Program && other.count == count;

  @override
  int get hashCode => count;
}

final class _Lines extends ProgramLinesElement<List<double>, double> {
  const _Lines(this.program, [this.inputs = 1]);

  @override
  final LineProgram<List<double>, double> program;

  @override
  final double inputs;
}

/// Packs [lines] into one batch, colored at each line's key as its gray
/// level.
List<PackedLineBatch> _pack(List<LinePrimitive> lines) => [
  if (lines.isNotEmpty)
    PackedLineBatch(
      key: 'gray',
      opacity: 1,
      carriesProgress: false,
      lines: packLineSegments(
        LineSegments(
          endpoints: Float32List.fromList([
            for (final line in lines) ...[
              line.start.x,
              line.start.y,
              line.start.z,
              line.end.x,
              line.end.y,
              line.end.z,
            ],
          ]),
          colors: Float32List.fromList([
            for (final line in lines) ...[
              line.key! as double,
              line.key! as double,
              line.key! as double,
              1,
            ],
          ]),
        ),
        widthPixels: 1,
      ),
    ),
];

/// Packs as [_pack] does, but throws for a line at gray level 0.
List<PackedLineBatch> _throwOnBlack(List<LinePrimitive> lines) {
  if (lines.any((line) => line.key == 0.0)) {
    throw StateError('thrown in the worker');
  }
  return _pack(lines);
}

void main() {
  late GeometryWorker worker;

  setUp(() => worker = GeometryWorker(pack: _pack));
  tearDown(() => worker.dispose());

  group('GeometryWorker build', () {
    test('returns the batches packing on this isolate would', () async {
      const program = _Program(3);

      final batches = await worker.build(_key, const _Lines(program));
      final here = _pack(program.build(program.prepare(), 1));

      expect(batches, hasLength(1));
      expect(batches!.single.key, 'gray');
      expect(batches.single.lines.positions, here.single.lines.positions);
      expect(batches.single.lines.colors, here.single.lines.colors);
    });

    test('returns an error to its request only and keeps the worker', () async {
      worker = GeometryWorker(pack: _throwOnBlack);
      await worker.build('other', const _Lines(_Program(2)));

      await expectLater(
        worker.build(_key, const _Lines(_Program(2), 0)),
        throwsA(isA<RemoteError>()),
      );

      expect(worker.isRunning, isTrue);
      expect(await worker.build(_key, const _Lines(_Program(2))), isNotEmpty);
      expect(worker.programTransfers, 2);
    });

    test('sends a program once, and a new program again', () async {
      await worker.build(_key, const _Lines(_Program(2)));
      await worker.build(_key, const _Lines(_Program(2), 0.5));
      expect(worker.programTransfers, 1);

      await worker.build(_key, const _Lines(_Program(3)));
      expect(worker.programTransfers, 2);
    });
  });

  group('GeometryWorker recolor', () {
    test("returns each batch's colors for the new inputs, sending no "
        'program', () async {
      const program = _Program(2);
      await worker.build(_key, const _Lines(program));

      final colors = await worker.recolor(_key, const _Lines(program, 0.5));
      final here = _pack(program.build(program.prepare(), 0.5));

      expect(colors!.single.colors, here.single.lines.colors);
      expect(colors.single.hasVertexColors, here.single.hasVertexColors);
      expect(worker.programTransfers, 1);
    });
  });

  group('GeometryWorker ordering', () {
    test('overtaken requests complete with null and only the newest is '
        'sent', () async {
      const program = _Program(2);
      await worker.build(_key, const _Lines(program));
      final sentBefore = worker.requestsSent;

      final inFlight = worker.build(_key, const _Lines(program));
      final queued = worker.build(_key, const _Lines(program));
      final newest = worker.recolor(_key, const _Lines(program, 0.5));

      expect(await inFlight, isNull);
      expect(await queued, isNull);
      expect(await newest, isNotNull);
      expect(worker.requestsSent - sentBefore, 2);
    });

    test('requests for different keys do not overtake each other', () async {
      final first = worker.build('a', const _Lines(_Program(1)));
      final second = worker.build('b', const _Lines(_Program(1)));

      expect(await first, isNotNull);
      expect(await second, isNotNull);
    });
  });

  group('GeometryWorker release', () {
    test(
      "forgets the key's program and completes its requests with null",
      () async {
        const program = _Program(2);
        await worker.build(_key, const _Lines(program));

        final inFlight = worker.build(_key, const _Lines(program));
        final queued = worker.build(_key, const _Lines(program));
        worker
          ..release(_key)
          ..release('never built');

        expect(await inFlight, isNull);
        expect(await queued, isNull);
        await worker.build(_key, const _Lines(program));
        expect(worker.programTransfers, 2);
      },
    );
  });

  group('GeometryWorker dispose', () {
    test(
      'completes outstanding requests with null and stops the isolate',
      () async {
        const program = _Program(2);
        await worker.build(_key, const _Lines(program));

        final inFlight = worker.build(_key, const _Lines(program));
        final queued = worker.build(_key, const _Lines(program));
        await worker.dispose();

        expect(await inFlight, isNull);
        expect(await queued, isNull);
        expect(worker.isRunning, isFalse);
      },
    );

    test('a request after dispose starts a new worker', () async {
      const program = _Program(2);
      await worker.build(_key, const _Lines(program));
      await worker.dispose();

      expect(await worker.build(_key, const _Lines(program)), isNotEmpty);
      expect(worker.programTransfers, 2);
    });
  });
}
