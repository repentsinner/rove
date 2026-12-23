// ignore_for_file: prefer-match-file-name

import 'dart:io';
import 'dart:math';

/// Generate a complex G-code file with a parameterized work envelope
/// and modal feed rates for performance testing of 3D rendering.
///
/// Usage: dart run tools/generate_gcode.dart [--width 285] [--depth 172] [--height 38]

class GCodeGenerator {
  final Map<String, double> workEnvelope;
  final List<Map<String, dynamic>> _commands = [];

  GCodeGenerator(this.workEnvelope);

  void addCommand(String cmd, [Map<String, dynamic>? kwargs]) {
    final entry = <String, dynamic>{'cmd': cmd};
    if (kwargs != null) entry.addAll(kwargs);
    _commands.add(entry);
  }

  void addComment(String text) => addCommand('comment', {'text': text});
  void addRaw(String gcode) => addCommand('raw', {'gcode': gcode});
  void addG0({double? x, double? y, double? z}) =>
      addCommand('G0', {'x': x, 'y': y, 'z': z});
  void addG1({double? x, double? y, double? z, int? f}) =>
      addCommand('G1', {'x': x, 'y': y, 'z': z, 'f': f});
  void addG2({double? x, double? y, double? i, double? j, int? f}) =>
      addCommand('G2', {'x': x, 'y': y, 'i': i, 'j': j, 'f': f});
  void addM3(int s) => addCommand('M3', {'s': s});
  void addM5() => addCommand('M5');
  void addM6(int t, String comment) =>
      addCommand('M6', {'t': t, 'comment': comment});
  void addDwell(double p) => addCommand('G4', {'p': p});

  void generateAndWrite(String filename) {
    final coords = _commands
        .where((c) => c['x'] != null || c['y'] != null || c['z'] != null)
        .toList();

    if (coords.isEmpty) {
      _writeFile(filename, _commands);
      stdout.writeln('No coordinates found to scale. Wrote unscaled G-code.');

      return;
    }

    final allX = coords.map((c) => c['x'] as double?).whereType<double>();
    final allY = coords.map((c) => c['y'] as double?).whereType<double>();
    final allZ = coords.map((c) => c['z'] as double?).whereType<double>();

    final minX = allX.reduce(min);
    final maxX = allX.reduce(max);
    final minY = allY.reduce(min);
    final maxY = allY.reduce(max);
    final minZ = allZ.reduce(min);
    final maxZ = allZ.reduce(max);

    final originalWidth = maxX - minX;
    final originalDepth = maxY - minY;
    final originalHeight = maxZ - minZ;

    final scales = <double>[
      if (originalWidth > 1e-6) workEnvelope['width']! / originalWidth,
      if (originalDepth > 1e-6) workEnvelope['depth']! / originalDepth,
      if (originalHeight > 1e-6) workEnvelope['height']! / originalHeight,
    ];
    final scaleFactor = scales.where((s) => s > 0).reduce(min);

    final transformed = _commands.map((cmd) {
      final c = Map<String, dynamic>.from(cmd);
      if (c['x'] != null) c['x'] = (c['x'] as double) - minX * scaleFactor;
      if (c['y'] != null) c['y'] = (c['y'] as double) - minY * scaleFactor;
      if (c['z'] != null) c['z'] = (c['z'] as double) - minZ * scaleFactor;
      // Scale arc offsets but only apply scale (no translation)
      if (c['i'] != null) c['i'] = (c['i'] as double) * scaleFactor;
      if (c['j'] != null) c['j'] = (c['j'] as double) * scaleFactor;

      return c;
    }).toList();

    _writeFile(filename, transformed);
  }

  void _writeFile(String filename, List<Map<String, dynamic>> commands) {
    final buf = StringBuffer();
    int? currentFeedRate;

    for (final cmdData in commands) {
      final cmd = cmdData['cmd'] as String;

      if (cmd == 'comment') {
        buf.writeln('; ${cmdData['text']}');
        continue;
      }
      if (cmd == 'raw') {
        buf.writeln(cmdData['gcode']);
        continue;
      }

      final parts = <String>[cmd];

      if (cmdData['t'] != null) parts.add('T${cmdData['t']}');
      if (cmdData['s'] != null) parts.add('S${cmdData['s']}');
      if (cmdData['p'] != null) {
        parts.add('P${(cmdData['p'] as double).toStringAsFixed(1)}');
      }
      if (cmdData['x'] != null) {
        parts.add('X${(cmdData['x'] as double).toStringAsFixed(3)}');
      }
      if (cmdData['y'] != null) {
        parts.add('Y${(cmdData['y'] as double).toStringAsFixed(3)}');
      }
      if (cmdData['z'] != null) {
        parts.add('Z${(cmdData['z'] as double).toStringAsFixed(3)}');
      }
      if (cmdData['i'] != null) {
        parts.add('I${(cmdData['i'] as double).toStringAsFixed(3)}');
      }
      if (cmdData['j'] != null) {
        parts.add('J${(cmdData['j'] as double).toStringAsFixed(3)}');
      }

      if (cmdData['f'] != null) {
        final feed = cmdData['f'] as int;
        if (currentFeedRate != feed) {
          parts.add('F$feed');
          currentFeedRate = feed;
        }
      }

      var line = parts.join(' ');
      if (cmdData['comment'] != null &&
          (cmdData['comment'] as String).isNotEmpty) {
        line += '  ; ${cmdData['comment']}';
      }

      buf.writeln(line);
    }

    File(filename).writeAsStringSync(buf.toString());
  }
}

final _random = Random();

int _randomSpindleSpeed() => 15000 + _random.nextInt(9001);

void _writeHeader(GCodeGenerator g) {
  g.addComment('Complex CNC Router Job - 10K Operations Performance Test');
  g.addComment('Generated for rove performance testing');
  g.addComment(
    'Scaled to Work Area: '
    '${g.workEnvelope['width']}x${g.workEnvelope['depth']}x${g.workEnvelope['height']}mm',
  );
  g.addComment('Includes multiple toolchanges and spindle speed variations');
  g.addRaw('G17 G21 G90 G64 P0.05');
  g.addG0(z: 25.0);
  g.addM6(1, 'Load Tool 1 - 6mm End Mill');
  g.addG0(z: 10.0);
  g.addRaw('');
}

void _generateSpiralPattern(
  GCodeGenerator g,
  double centerX,
  double centerY,
  double radius,
  int turns,
  int operationsCount,
) {
  g.addComment('===== SPIRAL PATTERN - $operationsCount operations =====');
  g.addM3(_randomSpindleSpeed());
  g.addDwell(2.0);

  final angleStep = (turns * 2 * pi) / operationsCount;
  final radiusStep = radius / operationsCount;

  for (var i = 0; i < operationsCount; i++) {
    final angle = i * angleStep;
    final r = i * radiusStep;
    final x = centerX + r * cos(angle);
    final y = centerY + r * sin(angle);
    final z = -0.5 - (i / operationsCount) * 1.5;

    if (i == 0) {
      g.addG0(x: x, y: y);
      g.addG1(z: z, f: 300);
    } else {
      g.addG1(x: x, y: y, f: 1000);
    }
  }

  g.addG0(z: 25.0);
  g.addM5();
  g.addRaw('');
}

void _generateGridPattern(
  GCodeGenerator g,
  double startX,
  double startY,
  double size,
  int count,
  int operationsCount,
) {
  g.addComment('===== GRID PATTERN - $operationsCount operations =====');
  g.addM3(_randomSpindleSpeed());
  g.addDwell(2.0);

  final step = size / count;
  var opCount = 0;

  for (var i = 0; i < count && opCount < operationsCount; i++) {
    for (var j = 0; j < count && opCount < operationsCount; j++) {
      final x = startX + i * step;
      final y = startY + j * step;

      if (opCount == 0) {
        g.addG0(x: x, y: y);
        g.addG1(z: -1.0, f: 300);
      }

      final patternType = opCount % 4;
      switch (patternType) {
        case 0:
          g.addG1(x: x + step / 2, y: y, f: 800);
          g.addG1(x: x + step / 2, y: y + step / 2);
          g.addG1(x: x, y: y + step / 2);
          g.addG1(x: x, y: y);
          opCount += 4;
        case 1:
          final radius = step / 4;
          final cx = x + step / 4;
          final cy = y + step / 4;
          g.addG0(x: cx + radius, y: cy);
          g.addG2(x: cx, y: cy + radius, i: -radius, j: 0.0);
          g.addG2(x: cx - radius, y: cy, i: 0.0, j: -radius);
          g.addG2(x: cx, y: cy - radius, i: radius, j: 0.0);
          g.addG2(x: cx + radius, y: cy, i: 0.0, j: radius);
          opCount += 4;
        case 2:
          g.addG1(x: x + step / 2, y: y + step / 2, f: 800);
          g.addG1(x: x, y: y + step / 2);
          g.addG1(x: x, y: y);
          opCount += 3;
        default:
          for (var k = 0; k < 8; k++) {
            final waveX = x + (k * step / 8);
            final waveY = y + step / 4 + (step / 4) * sin(k * pi / 4);
            g.addG1(x: waveX, y: waveY, f: 800);
            opCount++;
          }
      }
    }
  }

  g.addG0(z: 25.0);
  g.addM5();
  g.addRaw('');
}

void _generateTextEngraving(
  GCodeGenerator g,
  String text,
  double startX,
  double startY,
  double charSize,
  int operationsCount,
) {
  g.addComment(
    "===== TEXT ENGRAVING '$text' - $operationsCount operations =====",
  );
  g.addM3(_randomSpindleSpeed());
  g.addDwell(2.0);

  const charPatterns = <String, List<(double, double)>>{
    'g': [
      (0.4, 0.6),
      (0.4, 0.8),
      (0.2, 0.8),
      (0, 0.6),
      (0, 0.4),
      (0, 0.2),
      (0.2, 0),
      (0.4, 0),
      (0.4, 0.2),
      (0.4, -0.2),
      (0.2, -0.2),
      (0, -0.2),
    ],
    'h': [(0, 0), (0, 1), (0, 0.5), (0.2, 0.5), (0.4, 0.5), (0.4, 0)],
    's': [
      (0.4, 0.8),
      (0.2, 0.8),
      (0, 0.6),
      (0, 0.5),
      (0.2, 0.4),
      (0.4, 0.4),
      (0.4, 0.2),
      (0.2, 0),
      (0, 0),
    ],
    'e': [
      (0, 0.4),
      (0.4, 0.4),
      (0.4, 0.6),
      (0.2, 0.8),
      (0, 0.6),
      (0, 0.2),
      (0.2, 0),
      (0.4, 0),
    ],
    'n': [(0, 0), (0, 0.8), (0, 0.5), (0.2, 0.8), (0.4, 0.8), (0.4, 0)],
    'd': [
      (0.4, 0),
      (0.4, 1),
      (0.4, 0.8),
      (0.2, 0.8),
      (0, 0.6),
      (0, 0.2),
      (0.2, 0),
      (0.4, 0),
    ],
    'r': [(0, 0), (0, 0.8), (0, 0.5), (0.2, 0.8), (0.4, 0.6)],
  };

  var opCount = 0;
  var charX = startX;

  for (final char in text.split('')) {
    final pattern = charPatterns[char];
    if (pattern == null || opCount >= operationsCount) continue;

    var firstPoint = true;
    for (final point in pattern) {
      final x = charX + point.$1 * charSize;
      final y = startY + point.$2 * charSize;

      if (firstPoint) {
        g.addG0(x: x, y: y);
        g.addG1(z: -0.3, f: 200);
        firstPoint = false;
      } else {
        g.addG1(x: x, y: y, f: 400);
      }

      opCount++;
      if (opCount >= operationsCount) break;
    }

    g.addG0(z: 2.0);
    charX += charSize * 1.2;
  }

  g.addG0(z: 25.0);
  g.addM5();
  g.addRaw('');
}

int _kochSnowflakeSegment(
  GCodeGenerator g,
  double startX,
  double startY,
  double endX,
  double endY,
  int iteration,
  int maxIter,
) {
  if (iteration >= maxIter) {
    g.addG1(x: endX, y: endY, f: 600);

    return 1;
  }

  final dx = (endX - startX) / 3;
  final dy = (endY - startY) / 3;

  final x1 = startX + dx;
  final y1 = startY + dy;
  final x2 = startX + 2 * dx;
  final y2 = startY + 2 * dy;

  final halfSqrt3 = sqrt(3) / 2;
  final peakX = x1 + dx / 2 - dy * halfSqrt3;
  final peakY = y1 + dy / 2 + dx * halfSqrt3;

  var ops = 0;
  ops += _kochSnowflakeSegment(
    g,
    startX,
    startY,
    x1,
    y1,
    iteration + 1,
    maxIter,
  );
  ops += _kochSnowflakeSegment(g, x1, y1, peakX, peakY, iteration + 1, maxIter);
  ops += _kochSnowflakeSegment(g, peakX, peakY, x2, y2, iteration + 1, maxIter);
  ops += _kochSnowflakeSegment(g, x2, y2, endX, endY, iteration + 1, maxIter);

  return ops;
}

void _generateFractalPattern(
  GCodeGenerator g,
  double x,
  double y,
  double size,
  int depth,
  int operationsCount,
) {
  g.addComment('===== FRACTAL PATTERN - $operationsCount operations =====');
  g.addM3(_randomSpindleSpeed());
  g.addDwell(2.0);

  g.addG0(x: x, y: y);
  g.addG1(z: -1.0, f: 300);

  var totalOps = 0;
  const segments = 6;
  for (var i = 0; i < segments; i++) {
    if (totalOps >= operationsCount) break;
    final angle = (2 * pi * i) / segments;
    final endX = x + size * cos(angle);
    final endY = y + size * sin(angle);

    final remainingOps = operationsCount - totalOps;
    final maxDepth = min(
      depth,
      remainingOps > 1 ? (log(remainingOps) / ln2).toInt() : 1,
    );

    totalOps += _kochSnowflakeSegment(g, x, y, endX, endY, 0, maxDepth);
  }

  g.addG0(z: 25.0);
  g.addM5();
  g.addRaw('');
}

void _addToolChange(GCodeGenerator g, int toolNumber, String toolDescription) {
  g.addComment('===== TOOL CHANGE TO T$toolNumber =====');
  g.addG0(z: 25.0);
  g.addG0(x: 0, y: 0);
  g.addM5();
  g.addDwell(3.0);
  g.addM6(toolNumber, 'Change to Tool $toolNumber - $toolDescription');
  g.addDwell(5.0);
  g.addRaw('');
}

void main(List<String> args) {
  var width = 285.0;
  var depth = 172.0;
  var height = 38.0;

  // Simple argument parsing
  for (var i = 0; i < args.length; i++) {
    switch (args[i]) {
      case '--width':
        width = double.parse(args[++i]);
      case '--depth':
        depth = double.parse(args[++i]);
      case '--height':
        height = double.parse(args[++i]);
      case '--help':
        stdout.writeln('Usage: dart run tools/generate_gcode.dart [options]');
        stdout.writeln('');
        stdout.writeln('Options:');
        stdout.writeln(
          '  --width   Work envelope width (X-axis) in mm [default: 285.0]',
        );
        stdout.writeln(
          '  --depth   Work envelope depth (Y-axis) in mm [default: 172.0]',
        );
        stdout.writeln(
          '  --height  Work envelope height (Z-axis) in mm [default: 38.0]',
        );
        exit(0);
    }
  }

  final workEnvelope = {'width': width, 'depth': depth, 'height': height};

  final scriptDir = File(Platform.script.toFilePath()).parent.path;
  final projectRoot = Directory(scriptDir).parent.path;
  final filename = '$projectRoot/assets/complex_10k.nc';

  final generator = GCodeGenerator(workEnvelope);

  _writeHeader(generator);

  _generateSpiralPattern(generator, 50, 50, 40, 20, 2000);

  _addToolChange(generator, 2, '3mm Ball End Mill');
  _generateGridPattern(generator, 10, 10, 80, 20, 3000);

  _addToolChange(generator, 3, '1/8 V-Bit');
  _generateSpiralPattern(generator, 150, 50, 30, 15, 1500);

  _addToolChange(generator, 4, '0.5mm Engraving Bit');
  _generateTextEngraving(generator, 'rove', 20, 120, 10, 1000);

  _addToolChange(generator, 5, '2mm End Mill');
  _generateFractalPattern(generator, 150, 150, 25, 4, 1500);

  _addToolChange(generator, 6, '4mm Compression Bit');
  _generateGridPattern(generator, 120, 10, 60, 15, 1000);

  generator.addComment('===== FINISHING =====');
  generator.addG0(z: 25.0);
  generator.addG0(x: 0, y: 0);
  generator.addM5();
  generator.addRaw('M30');

  generator.generateAndWrite(filename);

  stdout.writeln('Generated G-code file: $filename');

  // Count operations and toolchanges
  final lines = File(filename).readAsLinesSync();
  final gLines = lines
      .where((l) => l.trimLeft().startsWith(RegExp(r'G[0-3]')))
      .length;
  final toolChanges = lines.where((l) => l.contains('M6')).length;
  final spindleCommands = lines.where((l) => l.contains('M3 S')).length;

  stdout.writeln('Total G-code operations: $gLines');
  stdout.writeln('Total tool changes: $toolChanges');
  stdout.writeln('Total spindle start commands: $spindleCommands');
  stdout.writeln('Spindle speed range: 15000-24000 RPM');
}
