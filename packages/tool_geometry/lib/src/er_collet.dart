import 'dart:math' as math;

import 'holder_definition.dart';

/// Half-angle of the ER collet's taper, its 8° setting angle, in degrees.
const double _taperDegrees = 8;

/// Degrees in a straight angle.
const double _straightAngleDegrees = 180;

/// ER8 lies outside ISO 15488, so it scales ER11's fitting.
const int _er8Size = 8;
const int _er11Size = 11;

/// One ER size's fitting from ISO 15488:2003, in mm, form A: the collet's
/// front face `d5`, largest diameter `d6`, front cone length `l4`, and
/// maximum length `l1` (Table 1); the holder pocket's minimum depth `l7`
/// (Table 2); and the nut's front bore `d10` and the collet face's recess
/// in it `l9` (Table 3).
typedef _Fitting = ({
  double d5,
  double d6,
  double l4,
  double l1,
  double l7,
  double d10,
  double l9,
});

const Map<int, _Fitting> _fittings = {
  11: (d5: 9.5, d6: 11.6, l4: 2.5, l1: 18, l7: 17, d10: 12.1, l9: 3.1),
  16: (d5: 13.8, d6: 17.1, l4: 4, l1: 27.5, l7: 22, d10: 17.71, l9: 4.7),
  20: (d5: 17.4, d6: 21.1, l4: 4.8, l1: 31.5, l7: 26.5, d10: 21.76, l9: 5.5),
  25: (d5: 22, d6: 26.1, l4: 5, l1: 34, l7: 29, d10: 26.64, l9: 5.7),
  32: (d5: 29.2, d6: 33.1, l4: 5.5, l1: 40, l7: 34, d10: 33.57, l9: 6.2),
  40: (d5: 36.2, d6: 41.1, l4: 7, l1: 46, l7: 38, d10: 41.86, l9: 7.7),
};

/// An ER collet and the fitting its size sets for the nut and holder.
///
/// The collet is interior detail: it sits inside the nut and the holder's
/// pocket, so it never changes a holder's outline or gauge line. Its
/// shape runs from its front face upward: a front cone from the face to
/// its largest diameter, then the 8° taper to its back end.
class ErCollet {
  /// The ER size, such as 16 for ER16.
  final int size;

  /// The collet's outline from its front face upward, in mm.
  final HolderDefinition shape;

  /// Height of the collet's face above the nut's front face, in mm: how
  /// far it sits inside the nut's front bore.
  final double recess;

  /// Diameter of the nut's front bore, in mm.
  final double nutBore;

  /// How far the collet stands out of the holder's pocket, in mm: its
  /// maximum length less the pocket's minimum depth.
  final double standOut;

  const ErCollet._({
    required this.size,
    required this.shape,
    required this.recess,
    required this.nutBore,
    required this.standOut,
  });

  /// The collet for ER [size]; throws [ArgumentError] for a size ISO 15488
  /// does not cover, except ER8, which scales ER11's fitting by 8/11.
  factory ErCollet.forSize(int size) {
    final fitting = _fittingFor(size);
    final taper = math.tan(_taperDegrees * math.pi / _straightAngleDegrees);
    final taperLength = fitting.l1 - fitting.l4;
    return ErCollet._(
      size: size,
      shape: HolderDefinition(
        segments: [
          HolderSegment(
            height: fitting.l4,
            lowerDiameter: fitting.d5,
            upperDiameter: fitting.d6,
          ),
          HolderSegment(
            height: taperLength,
            lowerDiameter: fitting.d6,
            upperDiameter: fitting.d6 - 2 * taperLength * taper,
          ),
        ],
      ),
      recess: fitting.l9,
      nutBore: fitting.d10,
      standOut: fitting.l1 - fitting.l7,
    );
  }

  static _Fitting _fittingFor(int size) {
    if (size == _er8Size) {
      final er11 = _fittings[_er11Size]!;
      const scale = _er8Size / _er11Size;
      return (
        d5: er11.d5 * scale,
        d6: er11.d6 * scale,
        l4: er11.l4 * scale,
        l1: er11.l1 * scale,
        l7: er11.l7 * scale,
        d10: er11.d10 * scale,
        l9: er11.l9 * scale,
      );
    }
    final fitting = _fittings[size];
    if (fitting == null) {
      throw ArgumentError.value(size, 'size', 'is not an ER collet size');
    }
    return fitting;
  }
}
