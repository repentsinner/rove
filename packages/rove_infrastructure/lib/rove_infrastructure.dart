library;

// DI modules (importable by an app shell)
export 'src/di/infrastructure_module.dart';
export 'src/di/injection.dart';
export 'src/di/injection.module.dart';
// Repository implementations (consumed by root-level DI wiring)
export 'src/repositories/communication_repository_impl.dart';
// Services (public API — consumed by app shell)
export 'src/services/communication_coordination_service.dart';
export 'src/services/logging_service.dart';
