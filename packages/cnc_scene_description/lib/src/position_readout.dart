import 'scene_layout_constants.dart';

/// The layout of a position readout: a legend naming the axes over one row
/// per labelled position, in monospaced columns.
///
/// The DRO draws it whole and the machine-position callout draws its rows,
/// so their columns cannot drift apart. Every column is as wide as its widest possible text,
/// so each axis keeps its decimal points in one column from row to row and
/// a redraw never shifts the text.
abstract final class PositionReadout {
  /// Label of the machine position row.
  static const machineLabel = 'MPos';

  /// Width of the label column: the widest label, `WPos (G59.3)`.
  static const _labelChars = 12;

  /// Width of a value column: the widest value, `-9999.999`.
  static const _valueChars = 9;

  /// Label of the work position row, tagged with the work coordinate
  /// system [wcsLabel] when known.
  static String workLabel(String? wcsLabel) =>
      wcsLabel == null || wcsLabel.isEmpty ? 'WPos' : 'WPos ($wcsLabel)';

  /// The row naming each axis over its column.
  static String legend() => _line('', ['X', 'Y', 'Z']);

  /// The row of [label]'s position, each value to
  /// [CncLayoutConstants.coordinatePrecision] decimal places.
  static String row(String label, double x, double y, double z) =>
      _line(label, [
        for (final value in [x, y, z])
          value.toStringAsFixed(CncLayoutConstants.coordinatePrecision),
      ]);

  /// A row of [label] with one [value], already formatted, in the first
  /// axis column. The DRO sets its feed and spindle rows this way, so their
  /// values line up with the positions below.
  static String field(String label, String value) => _line(label, [value]);

  /// Width of a full row in characters.
  static const width = _labelChars + _axes * (1 + _valueChars);

  static const _axes = 3;

  /// The widest pair of rows: a work over a machine row with the widest
  /// label and values. A box that fits it fits the machine-position
  /// callout's every text.
  static String get widest => [
    row(workLabel(_widestWcs), _widestValue, _widestValue, _widestValue),
    row(machineLabel, _widestValue, _widestValue, _widestValue),
  ].join('\n');

  static const _widestWcs = 'G59.3';
  static const _widestValue = -9999.999;

  /// The row of [label] when its position is not known.
  static String unset(String label) => '${label.padLeft(_labelChars)} not set';

  static String _line(String label, List<String> cells) => [
    label.padLeft(_labelChars),
    for (final cell in cells) cell.padLeft(_valueChars),
  ].join(' ');
}
