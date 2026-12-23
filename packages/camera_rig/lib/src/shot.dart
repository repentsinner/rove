import 'package:vector_math/vector_math_64.dart';

/// A position the subject expects to pass through, [after] from now.
class Waypoint {
  const Waypoint({required this.position, required this.after});

  /// Where the subject will be.
  final Vector3 position;

  /// How long from now the subject will be there.
  final Duration after;
}

/// Something that moves, which the camera keeps in view.
class Subject {
  const Subject({required this.position, this.lookahead = const []});

  /// Where the subject is now.
  final Vector3 position;

  /// The positions the subject expects to pass through, each with its time
  /// from now. A subject with none reaches only its [position].
  final List<Waypoint> lookahead;
}

/// What the camera keeps in view: an optional region and an optional
/// subject.
class Shot {
  const Shot({this.region, this.subject});

  /// A box to keep in view.
  final Aabb3? region;

  /// A moving subject to keep in view, with the ground it will cover next.
  final Subject? subject;
}
