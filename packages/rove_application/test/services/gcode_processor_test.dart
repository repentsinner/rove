import 'dart:async';

import 'package:gcode_core/gcode_core.dart';
import 'package:rove_application/src/services/gcode_processor.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

GCodeFile _program(String name, {String content = 'G1 X1 F100\nG1 X2'}) =>
    GCodeFile(filename: name, content: content);

/// Parses the test ends by hand, in the order they were started.
final class _HeldParser {
  final started = <Completer<GCodePath>>[];

  Future<GCodePath> parse(String content, DistanceMode _, UnitMode _) {
    final parse = Completer<GCodePath>();
    started.add(parse);
    return parse.future;
  }

  Future<void> finish(int index) async {
    started[index].complete(GCodeParser().parseString('G1 X1 F100'));
    await pumpEventQueue();
  }

  Future<void> fail(int index) async {
    started[index].completeError(StateError('parser fault'));
    await pumpEventQueue();
  }
}

/// The program and the kind of each event, without the started ones.
List<String> _names(List<GCodeProcessingEvent> events) => [
  for (final event in events)
    switch (event) {
      GCodeProcessingStarted() => 'started ${event.file.filename}',
      GCodeProcessingParsing(:final key) =>
        'parsing ${event.file.filename} ${key.startDistanceMode.name}',
      GCodeProcessingCompleted(:final key) =>
        'completed ${event.file.filename} ${key.startDistanceMode.name}',
      GCodeProcessingFailed() => 'failed ${event.file.filename}',
      GCodeProcessingCleared() => 'cleared ${event.file.filename}',
    },
];

void main() {
  test('parses a program without holding the isolate that asked', () async {
    final processor = GCodeProcessor();
    addTearDown(processor.dispose);

    final done = processor.processFile(_program('a.nc'));
    // A parse on this isolate would end before the next event runs.
    await Future<void>.delayed(Duration.zero);
    expect(processor.isProcessing, isTrue);

    await done;
    expect(processor.isProcessing, isFalse);
    expect(processor.currentParsedData?.motionCommands, hasLength(2));
  });

  test('reports a program with no moves as one it could not read', () async {
    final processor = GCodeProcessor();
    addTearDown(processor.dispose);

    await expectLater(
      processor.processFile(_program('empty.nc', content: '(no moves)')),
      throwsA(isA<GCodeProcessingException>()),
    );
    expect(processor.hasValidFile, isFalse);
  });

  group('while a parse is in flight', () {
    late _HeldParser parser;
    late GCodeProcessor processor;
    late List<GCodeProcessingEvent> events;

    setUp(() {
      parser = _HeldParser();
      processor = GCodeProcessor(parse: parser.parse);
      events = [];
      processor.events.listen(events.add);
    });
    tearDown(() => processor.dispose());

    test('the processor holds no parse of the program', () async {
      unawaited(processor.processFile(_program('a.nc')));
      await pumpEventQueue();

      expect(processor.isProcessing, isTrue);
      expect(processor.hasValidFile, isFalse);
      expect(processor.currentParsedData, isNull);
      expect(processor.currentParseKey?.program.filename, 'a.nc');
    });

    test('another program supersedes it', () async {
      final older = processor.processFile(_program('a.nc'));
      final newer = processor.processFile(_program('b.nc'));
      await parser.finish(1);
      await newer;
      final shown = processor.currentParsedData;

      await parser.finish(0);
      await older;

      expect(processor.currentFile?.filename, 'b.nc');
      expect(processor.currentParsedData, same(shown));
      expect(_names(events), [
        'started a.nc',
        'parsing a.nc absolute',
        'started b.nc',
        'parsing b.nc absolute',
        'completed b.nc absolute',
      ]);
    });

    test('a superseded parse that fails reports nothing', () async {
      final older = processor.processFile(_program('a.nc'));
      final newer = processor.processFile(_program('b.nc'));
      await parser.fail(0);
      await older;
      await parser.finish(1);
      await newer;

      expect(processor.hasValidFile, isTrue);
      expect(events.whereType<GCodeProcessingFailed>(), isEmpty);
    });

    test('a clear supersedes it', () async {
      final done = processor.processFile(_program('a.nc'));
      processor.clearCurrentFile();
      await parser.finish(0);
      await done;

      expect(processor.currentFile, isNull);
      expect(processor.currentParsedData, isNull);
      expect(processor.isProcessing, isFalse);
      expect(_names(events).last, 'cleared a.nc');
    });

    test('other start modes supersede it', () async {
      final done = processor.processFile(_program('a.nc'));
      processor.reparse(
        startDistanceMode: .incremental,
        startUnits: .millimeters,
      );
      await parser.finish(0);
      await done;
      expect(processor.isProcessing, isTrue);

      await parser.finish(1);

      expect(processor.isProcessing, isFalse);
      expect(_names(events), [
        'started a.nc',
        'parsing a.nc absolute',
        'parsing a.nc incremental',
        'completed a.nc incremental',
      ]);
    });

    test('the same start modes start no other', () async {
      unawaited(processor.processFile(_program('a.nc')));
      processor.reparse(startDistanceMode: .absolute, startUnits: .millimeters);
      await pumpEventQueue();

      expect(parser.started, hasLength(1));
    });
  });

  test('a program that could not be read is not parsed again', () async {
    final parser = _HeldParser();
    final processor = GCodeProcessor(parse: parser.parse);
    addTearDown(processor.dispose);
    final done = expectLater(
      processor.processFile(_program('a.nc')),
      throwsA(isA<GCodeProcessingException>()),
    );
    await parser.fail(0);
    await done;

    processor.reparse(startDistanceMode: .incremental, startUnits: .inches);

    expect(parser.started, hasLength(1));
  });
}
