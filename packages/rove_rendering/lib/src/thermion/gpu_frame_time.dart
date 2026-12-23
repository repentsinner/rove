/// The time the GPU spent on one frame the renderer drew.
///
/// The 3D view renders on its own thread into a texture, so Flutter's
/// frame timings leave this work out (§spec:frame-budget-ratchet).
class GpuFrameTime {
  const GpuFrameTime({required this.frameId, required this.duration});

  /// The renderer's frame identifier, increasing by frame. Successive
  /// history reads overlap, so a reader drops ids it has already seen.
  final int frameId;

  /// GPU time for the frame.
  final Duration duration;

  @override
  bool operator ==(Object other) =>
      other is GpuFrameTime &&
      other.frameId == frameId &&
      other.duration == duration;

  @override
  int get hashCode => Object.hash(frameId, duration);

  @override
  String toString() => 'GpuFrameTime(#$frameId, $duration)';
}
