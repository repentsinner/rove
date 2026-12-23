import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';

/// Feed rate information value object
@immutable
class FeedState extends Equatable {
  final double rate; // units per minute
  final double targetRate; // units per minute
  final String units; // "mm/min" or "inch/min"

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
