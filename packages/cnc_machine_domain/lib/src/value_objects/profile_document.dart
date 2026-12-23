import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';

/// A machine profile in its portable form: the text of an exported
/// profile file.
///
/// Opaque above the repository. Only the repository knows the format, so
/// the format can change without touching what carries the document.
@immutable
class ProfileDocument extends Equatable {
  /// The file's text.
  final String content;

  const ProfileDocument(this.content);

  @override
  List<Object?> get props => [content];
}

/// A [ProfileDocument] that is not a profile the repository can read.
class InvalidProfileDocument implements Exception {
  final String message;

  const InvalidProfileDocument(this.message);

  @override
  String toString() => 'InvalidProfileDocument: $message';
}
