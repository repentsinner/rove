import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';

/// Represents a group of related alarm or error conditions
@immutable
class ConditionGroup extends Equatable {
  final int id;
  final String name;
  final String? description;
  final int? parentId;
  final DateTime createdAt;

  const ConditionGroup({
    required this.id,
    required this.name,
    this.description,
    this.parentId,
    required this.createdAt,
  });

  @override
  List<Object?> get props => [id, name, description, parentId, createdAt];

  ConditionGroup copyWith({
    int? id,
    String? name,
    String? description,
    int? parentId,
    DateTime? createdAt,
  }) {
    return ConditionGroup(
      id: id ?? this.id,
      name: name ?? this.name,
      description: description ?? this.description,
      parentId: parentId ?? this.parentId,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  /// Whether this is a top-level group (no parent)
  bool get isTopLevel => parentId == null;

  /// Display name with fallback
  String get displayName => name;

  /// Display description with fallback
  String get displayDescription => description ?? 'Group $id';

  @override
  String toString() {
    return 'ConditionGroup($id: $name)';
  }
}
