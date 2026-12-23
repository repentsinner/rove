import 'package:thermion_dart/thermion_dart.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

/// An asset that records the transforms set on it and fails on any other
/// call.
class RecordingAsset implements ThermionAsset<dynamic> {
  /// The transforms set on this asset, in order.
  final List<vm.Matrix4> transforms = [];

  /// The last transform set, or null before the first.
  vm.Matrix4? get transform => transforms.lastOrNull;

  @override
  Future<void> setTransform(
    vm.Matrix4 transform, {
    ThermionEntity? entity,
  }) async => transforms.add(transform.clone());

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw Exception('not faked: ${invocation.memberName}');
}
