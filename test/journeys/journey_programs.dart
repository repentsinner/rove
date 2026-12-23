/// Programs more than one journey runs. Home is the positive end of
/// travel, so each moves negative of where the machine rests after
/// bring-up, and comes back.
abstract final class JourneyPrograms {
  /// The name the square is put under.
  static const String squareName = 'journey_square.nc';

  /// A small square in relative moves that ends where it started, in about
  /// ten seconds, so a run is still under way when the operator acts on it.
  /// LinuxCNC ends a file with no program end on an error, so the program
  /// ends as an operator's does.
  static final String square = () {
    const step = _squareSideMm / _segmentsPerSide;
    String side(String axis, double delta) =>
        List.filled(_segmentsPerSide, 'G1 $axis$delta').join('\n');
    return [
      'G21 G91',
      'G1 F$_squareFeed',
      side('X', -step),
      side('Y', -step),
      side('X', step),
      side('Y', step),
      'G90',
      'M2',
      '',
    ].join('\n');
  }();

  /// A 0-based file line some way past the square's first move, which a
  /// run has reached once it is moving along the square.
  static const int squareUnderWay = _squareFirstMove + 4;

  /// The 0-based file line of the square's move a machine at machine X
  /// [x] is on, along the square's first side from a run begun at machine
  /// X [startX]: read from where the controller puts the machine, so it
  /// is the controller's own account of the line it reached. A machine at
  /// the end of a move is on the next. Null past the first side.
  static int? squareLineAt({required double startX, required double x}) {
    const step = _squareSideMm / _segmentsPerSide;
    final segment = ((startX - x) / step).floor();
    if (segment < 0 || segment >= _segmentsPerSide) return null;
    return _squareFirstMove + segment;
  }

  /// The square's feed in millimetres a minute.
  static const int _squareFeed = 120;

  /// The square's segments per side, short so the run reports line after
  /// line, and the length of a side in millimetres. A segment is a quarter
  /// millimetre, which binary floating point holds exactly, so the square
  /// closes where it began: LinuxCNC homes at the positive end of travel,
  /// and a return that overshot it by a rounding error would cross the
  /// limit.
  static const int _segmentsPerSide = 20;
  static const double _squareSideMm = 5;

  /// The 0-based file line of the square's first move.
  static const int _squareFirstMove = 2;
}
