import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';

/// Active G/M codes on the machine value object
@immutable
class ActiveCodes extends Equatable {
  final List<String> gCodes; // Active G codes (e.g., "G90", "G54")
  final List<String> mCodes; // Active M codes (e.g., "M3", "M8")

  ActiveCodes({List<String> gCodes = const [], List<String> mCodes = const []})
    : gCodes = List.unmodifiable(gCodes),
      mCodes = List.unmodifiable(mCodes);

  @override
  List<Object?> get props => [gCodes, mCodes];

  ActiveCodes copyWith({List<String>? gCodes, List<String>? mCodes}) {
    return ActiveCodes(
      gCodes: gCodes ?? this.gCodes,
      mCodes: mCodes ?? this.mCodes,
    );
  }

  /// Get all active codes as a single list
  List<String> get allCodes => [...gCodes, ...mCodes];

  /// Check if a specific code is active
  bool hasCode(String code) {
    final upperCode = code.toUpperCase();

    return gCodes.contains(upperCode) || mCodes.contains(upperCode);
  }

  @override
  String toString() {
    final codes = allCodes.join(', ');

    return 'ActiveCodes($codes)';
  }
}
