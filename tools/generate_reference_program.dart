// ignore_for_file: prefer-match-file-name

import 'dart:io';
import 'dart:math' as math;

/// Writes the reference program that the frame budget is measured against
/// (§spec:frame-budget-ratchet).
///
/// The program is synthetic and deterministic: a raster finishing pass over
/// a relief surface followed by helical bores, so it exercises linear moves,
/// rapids, and arc tessellation. The scene count budget test builds the same
/// program in memory, so the file is generated rather than committed.
///
/// Usage: dart run tools/generate_reference_program.dart [output.nc]
void main(List<String> args) {
  final path = args.isNotEmpty ? args.first : 'reference_program.nc';
  File(path).writeAsStringSync(referenceProgram());
  stdout.writeln('Wrote $referenceRasterSegments raster segments to $path');
}

/// Raster columns per row: one cutting segment between adjacent columns.
const _rasterColumns = 241;

/// Raster rows across the stock.
const _rasterRows = 500;

/// Column pitch in mm. Long enough that no segment is joined as short.
const _columnPitch = 1.0;

/// Row pitch in mm.
const _rowPitch = 0.5;

/// Cutting segments in the raster pass.
const referenceRasterSegments = (_rasterColumns - 1) * _rasterRows;

/// Helical bores after the raster pass, laid out on a grid.
const _boreColumns = 6;
const _boreRows = 4;
const _boreRadius = 6.0;
const _boreSpacing = 40.0;
const _boreTurns = 3;
const _boreTurnDepth = 1.0;

const _safeZ = 5.0;
const _surfaceDepth = -2.0;
const _reliefAmplitude = 1.5;
const _reliefPeriodX = 20.0;
const _reliefPeriodY = 15.0;
const _feedRate = 1800;
const _plungeFeedRate = 300;
const _spindleSpeed = 18000;

/// Depth of the relief surface at ([x], [y]).
double _relief(double x, double y) =>
    _surfaceDepth -
    _reliefAmplitude *
        math.sin(x / _reliefPeriodX) *
        math.cos(y / _reliefPeriodY);

String _mm(double value) => value.toStringAsFixed(3);

/// The reference program's G-code text.
String referenceProgram() {
  final out = StringBuffer()
    ..writeln('(Rove frame budget reference program)')
    ..writeln('G90 G21 G17')
    ..writeln('M3 S$_spindleSpeed')
    ..writeln('G0 Z${_mm(_safeZ)}')
    ..writeln('G0 X0.000 Y0.000');

  // Raster: serpentine rows over the relief surface.
  for (var row = 0; row < _rasterRows; row++) {
    final y = row * _rowPitch;
    final forward = row.isEven;
    for (var i = 0; i < _rasterColumns; i++) {
      final column = forward ? i : _rasterColumns - 1 - i;
      final x = column * _columnPitch;
      final z = _relief(x, y);
      if (row == 0 && i == 0) {
        out.writeln('G1 Z${_mm(z)} F$_plungeFeedRate');
        out.writeln('G1 X${_mm(x)} Y${_mm(y)} Z${_mm(z)} F$_feedRate');
      } else {
        out.writeln('G1 X${_mm(x)} Y${_mm(y)} Z${_mm(z)}');
      }
    }
  }
  out.writeln('G0 Z${_mm(_safeZ)}');

  // Bores: rapid over, plunge to the surface, helix down, retract.
  for (var row = 0; row < _boreRows; row++) {
    for (var column = 0; column < _boreColumns; column++) {
      final cx = _boreSpacing * (column + 0.5);
      final cy = _boreSpacing * (row + 0.5);
      final startX = cx + _boreRadius;
      out
        ..writeln('G0 X${_mm(startX)} Y${_mm(cy)}')
        ..writeln('G1 Z${_mm(_surfaceDepth)} F$_plungeFeedRate');
      // Each turn is two half circles: a full circle's start and end
      // coincide, which leaves its sweep ambiguous.
      for (var turn = 1; turn <= _boreTurns; turn++) {
        final z = _surfaceDepth - turn * _boreTurnDepth;
        final midZ = z + _boreTurnDepth / 2;
        out
          ..writeln(
            'G2 X${_mm(cx - _boreRadius)} Y${_mm(cy)} Z${_mm(midZ)} '
            'I${_mm(-_boreRadius)} J0.000 F$_feedRate',
          )
          ..writeln(
            'G2 X${_mm(startX)} Y${_mm(cy)} Z${_mm(z)} '
            'I${_mm(_boreRadius)} J0.000',
          );
      }
      out.writeln('G0 Z${_mm(_safeZ)}');
    }
  }

  out
    ..writeln('M5')
    ..writeln('M30');

  return out.toString();
}
