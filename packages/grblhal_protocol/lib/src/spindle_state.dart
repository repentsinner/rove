import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';

/// Spindle information value object
@immutable
class SpindleState extends Equatable {
  final bool isRunning;
  final double speed; // RPM
  final double targetSpeed; // RPM
  final bool isClockwise;

  const SpindleState({
    required this.isRunning,
    required this.speed,
    required this.targetSpeed,
    this.isClockwise = true,
  });

  @override
  List<Object?> get props => [isRunning, speed, targetSpeed, isClockwise];

  SpindleState copyWith({
    bool? isRunning,
    double? speed,
    double? targetSpeed,
    bool? isClockwise,
  }) {
    return SpindleState(
      isRunning: isRunning ?? this.isRunning,
      speed: speed ?? this.speed,
      targetSpeed: targetSpeed ?? this.targetSpeed,
      isClockwise: isClockwise ?? this.isClockwise,
    );
  }

  @override
  String toString() {
    final direction = isClockwise ? 'CW' : 'CCW';
    final status = isRunning ? 'Running' : 'Stopped';

    return 'SpindleState($status, ${speed.toStringAsFixed(0)} RPM $direction)';
  }
}
