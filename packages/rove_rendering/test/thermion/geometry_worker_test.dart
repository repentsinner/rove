import 'dart:isolate';
import 'dart:typed_data';

import 'package:cnc_scene_description/cnc_scene_description.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:rove_rendering/rove_rendering.dart';
import 'package:rove_rendering/src/thermion/cnc_scene_drawing.dart';
import 'package:rove_rendering/src/thermion/scene_line_data.dart';
import 'package:tech_vis_thermion/tech_vis_thermion.dart'
    show GeometryWorker, LineBatchColors, PackedLineBatch, srgbToLinear;

const _key = 'gcode';

ToolpathProgram _program([String extra = '']) => ToolpathProgram(
  text: 'G0 X0 Y0 Z5\nG1 Z-1 F300\nG1 X10 Y0\nG2 X20 Y0 I5 J0\n$extra',
  startDistanceMode: .absolute,
  startUnits: .millimeters,
);

ToolpathSource _source(
  ToolpathProgram program, {
  Set<int> violations = const {},
}) => ToolpathSource(
  program: program,
  style: ToolpathStyle(theme: VisualizerTheme.createTheme(.classic)),
  violatingMotionIndices: violations,
);

/// Pack [lines] as the worker does, but throw an [Error] when one is a
/// violation.
List<PackedLineBatch> _throwOnViolations(List<LinePrimitive> lines) {
  if (lines.any(
    (line) => switch (line.key) {
      ToolpathSegmentKey(isViolation: true) => true,
      _ => false,
    },
  )) {
    throw StateError('thrown in the worker');
  }

  return packSceneLines(lines);
}

extension on ToolpathSource {
  /// The segments a build on this isolate derives, parsing the program here.
  List<LinePrimitive> segments() => buildSegments(program.parse());
}

void main() {
  late GeometryWorker worker;

  setUp(() => worker = cncGeometryWorker());

  tearDown(() async {
    await worker.dispose();
  });

  /// @spec §spec:off-isolate-geometry — the toolpath is derived, tessellated, and packed on a long-lived background isolate
  group('GeometryWorker build', () {
    test('returns the batches packing on this isolate would', () async {
      final source = _source(_program(), violations: const {2});

      final built = await worker.build(_key, source);
      final here = packSceneLines(source.segments());

      expect(built, isNotNull);
      expect(built!.map((b) => b.key), here.map((b) => b.key));
      for (var i = 0; i < here.length; i++) {
        expect(built[i].lines.positions, here[i].lines.positions);
        expect(built[i].lines.uvs, here[i].lines.uvs);
        expect(built[i].lines.uvs1, here[i].lines.uvs1);
        expect(built[i].lines.attribute0, here[i].lines.attribute0);
        expect(built[i].lines.colors, here[i].lines.colors);
        expect(built[i].lines.indices, here[i].lines.indices);
        expect(built[i].hasVertexColors, here[i].hasVertexColors);
        expect(built[i].carriesProgress, here[i].carriesProgress);
      }
    });

    test('parses the program in its start modes', () async {
      const text = 'G1 X1 Y0 Z0 F300\nG1 X2 Y0 Z0\n';
      ToolpathSource inUnits(UnitMode units) => _source(
        ToolpathProgram(
          text: text,
          startDistanceMode: .absolute,
          startUnits: units,
        ),
      );

      final inches = await worker.build(_key, inUnits(.inches));
      final here = packSceneLines(inUnits(.inches).segments());
      final millimetres = packSceneLines(inUnits(.millimeters).segments());

      final cut = inches!.singleWhere((b) => b.key == LineCategory.linearMove);
      expect(
        cut.lines.positions,
        here
            .singleWhere((b) => b.key == LineCategory.linearMove)
            .lines
            .positions,
      );
      expect(
        cut.lines.positions,
        isNot(
          millimetres
              .singleWhere((b) => b.key == LineCategory.linearMove)
              .lines
              .positions,
        ),
      );
    });

    test('carries the app theme to the worker', () async {
      final theme = VisualizerTheme.createTheme(.classic);
      final source = ToolpathSource(
        program: const ToolpathProgram(
          text: 'G0 X0 Y0 Z5\nG1 X10 F300\n',
          startDistanceMode: .absolute,
          startUnits: .millimeters,
        ),
        style: ToolpathStyle(theme: theme),
      );

      final batches = await worker.build(_key, source);

      final cut = batches!.singleWhere((b) => b.key == LineCategory.linearMove);
      final color = theme.colorOf(LineCategory.linearMove);
      expect(cut.hasVertexColors, isTrue);
      expect(cut.lines.colors.sublist(0, 4), [
        closeTo(srgbToLinear(color.r), 1e-6),
        closeTo(srgbToLinear(color.g), 1e-6),
        closeTo(srgbToLinear(color.b), 1e-6),
        color.a,
      ]);
    });

    test('returns an error to its request only and keeps the worker', () async {
      worker = GeometryWorker(pack: _throwOnViolations);
      final program = _program();
      await worker.build('other', _source(program));

      await expectLater(
        worker.build(_key, _source(program, violations: const {2})),
        throwsA(
          isA<RemoteError>().having(
            (e) => e.toString(),
            'error',
            contains('thrown in the worker'),
          ),
        ),
      );

      expect(worker.isRunning, isTrue);
      expect(await worker.build(_key, _source(program)), isNotEmpty);
      expect(await worker.recolor('other', _source(program)), isNotEmpty);
      // Both keys kept their program.
      expect(worker.programTransfers, 2);
    });

    test('sends a program to the worker once', () async {
      final program = _program();

      await worker.build(_key, _source(program));
      await worker.build(_key, _source(program, violations: const {2}));
      await worker.recolor(_key, _source(program, violations: const {3}));

      expect(worker.programTransfers, 1);
    });

    test('sends a newly loaded program', () async {
      await worker.build(_key, _source(_program()));
      await worker.build(_key, _source(_program('G1 X30\n')));

      expect(worker.programTransfers, 2);
    });
  });

  /// @spec §spec:off-isolate-geometry — a recolor sends only the changed inputs and returns colors only
  group('GeometryWorker recolor', () {
    test('returns each batch\'s colors for the new inputs', () async {
      final program = _program();
      await worker.build(_key, _source(program));

      final recolored = _source(program, violations: const {2});
      final colors = await worker.recolor(_key, recolored);
      final here = packSceneLines(recolored.segments());

      expect(colors, isNotNull);
      expect(colors, hasLength(here.length));
      for (var i = 0; i < here.length; i++) {
        expect(colors![i].colors, here[i].lines.colors);
        expect(colors[i].vertexCount, here[i].vertexCount);
        expect(colors[i].hasVertexColors, here[i].hasVertexColors);
      }
    });

    test('sends no program for a recolor of a built program', () async {
      final program = _program();
      await worker.build(_key, _source(program));
      final before = worker.programTransfers;

      await worker.recolor(_key, _source(program, violations: const {2}));

      expect(worker.programTransfers - before, 0);
    });
  });

  /// @spec §spec:off-isolate-geometry — a request overtaken by newer input is discarded
  group('GeometryWorker ordering', () {
    test('each awaited request returns its own result', () async {
      final program = _program();

      final plain = await worker.recolor(_key, _source(program));
      final tinted = await worker.recolor(
        _key,
        _source(program, violations: const {2}),
      );

      List<Float32List> colorsOf(List<LineBatchColors>? batches) => [
        for (final batch in batches!) batch.colors,
      ];
      List<Float32List> packedColors(Set<int> violations) => [
        for (final batch in packSceneLines(
          _source(program, violations: violations).segments(),
        ))
          batch.lines.colors,
      ];
      expect(colorsOf(plain), packedColors(const {}));
      expect(colorsOf(tinted), packedColors(const {2}));
      expect(colorsOf(tinted), isNot(colorsOf(plain)));
    });

    test('overtaken requests complete with null and only the newest '
        'result is returned', () async {
      final program = _program();
      // Warm up: spawn the worker and hand it the program.
      await worker.build(_key, _source(program));
      final sentBefore = worker.requestsSent;

      final inFlight = worker.build(_key, _source(program));
      final queued = worker.build(_key, _source(program));
      final newest = worker.recolor(
        _key,
        _source(program, violations: const {2}),
      );

      expect(await inFlight, isNull);
      expect(await queued, isNull);
      final colors = await newest;
      expect(colors, isNotNull);
      final expected = packSceneLines(
        _source(program, violations: const {2}).segments(),
      );
      expect(colors!.first.colors, expected.first.lines.colors);
      // The queued request was replaced before it was sent.
      expect(worker.requestsSent - sentBefore, 2);
    });

    test('requests for different keys do not overtake each other', () async {
      final program = _program();

      final first = worker.build('a', _source(program));
      final second = worker.build('b', _source(program));

      expect(await first, isNotNull);
      expect(await second, isNotNull);
    });
  });

  /// @spec §spec:off-isolate-geometry — a cleared category releases its program
  group('GeometryWorker release', () {
    test('forgets the key\'s program', () async {
      final program = _program();
      await worker.build(_key, _source(program));

      worker.release(_key);
      await worker.build(_key, _source(program));

      expect(worker.programTransfers, 2);
    });

    test('keeps the programs of other keys', () async {
      final program = _program();
      await worker.build('a', _source(program));
      await worker.build('b', _source(program));

      worker.release('a');
      await worker.build('b', _source(program));

      expect(worker.programTransfers, 2);
    });

    test('completes the key\'s outstanding requests with null', () async {
      final program = _program();
      await worker.build(_key, _source(program));

      final inFlight = worker.build(_key, _source(program));
      final queued = worker.build(_key, _source(program));
      worker.release(_key);

      expect(await inFlight, isNull);
      expect(await queued, isNull);
    });
  });

  /// @spec §spec:off-isolate-geometry — the worker shuts down with its backend
  group('GeometryWorker dispose', () {
    test('completes outstanding requests with null', () async {
      final program = _program();
      await worker.build(_key, _source(program));

      final inFlight = worker.build(_key, _source(program));
      final queued = worker.build(_key, _source(program));
      await worker.dispose();

      expect(await inFlight, isNull);
      expect(await queued, isNull);
    });

    test('stops the worker isolate', () async {
      await worker.build(_key, _source(_program()));
      expect(worker.isRunning, isTrue);

      await worker.dispose();

      expect(worker.isRunning, isFalse);
    });

    test('a request after dispose starts a new worker', () async {
      final program = _program();
      await worker.build(_key, _source(program));
      await worker.dispose();

      final built = await worker.build(_key, _source(program));

      expect(built, isNotEmpty);
      // The new worker holds no program, so it is sent again.
      expect(worker.programTransfers, 2);
    });
  });
}
