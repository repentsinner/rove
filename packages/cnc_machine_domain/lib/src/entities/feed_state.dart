import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';

/// Feed rate information value object.
@immutable
class FeedState extends Equatable {
  final double rate;
  final double targetRate;
  final String units;

  const FeedState({
    required this.rate,
    required this.targetRate,
    this.units = 'mm/min',
  });

  @override
  List<Object?> get props => [rate, targetRate, units];

  FeedState copyWith({double? rate, double? targetRate, String? units}) {
    return FeedState(
      rate: rate ?? this.rate,
      targetRate: targetRate ?? this.targetRate,
      units: units ?? this.units,
    );
  }

  @override
  String toString() {
    return 'FeedState(${rate.toStringAsFixed(1)} $units)';
  }
}
