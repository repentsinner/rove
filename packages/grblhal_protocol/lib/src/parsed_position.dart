import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';

/// Lightweight coordinate type for parsed grblHAL position reports.
///
/// Carries raw axis values from status reports without the richer
/// semantics (unit handling, distance calculations) of the domain Point type.
@immutable
class ParsedPosition extends Equatable {
  final double x;
  final double y;
  final double z;
  final double? a;
  final double? b;
  final double? c;

  const ParsedPosition({
    required this.x,
    required this.y,
    required this.z,
    this.a,
    this.b,
    this.c,
  });

  @override
  List<Object?> get props => [x, y, z, a, b, c];

  @override
  String toString() {
    final buf = StringBuffer('ParsedPosition($x, $y, $z');
    if (a != null) buf.write(', a: $a');
    if (b != null) buf.write(', b: $b');
    if (c != null) buf.write(', c: $c');
    buf.write(')');
    return buf.toString();
  }
}
