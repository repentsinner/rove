import 'package:injectable/injectable.dart';

// ignore: unused_import
import 'injection.module.dart';

/// Micro-package DI entry point for rove_infrastructure.
///
/// The generated [RoveInfrastructurePackageModule] is referenced by the root
/// app's `@InjectableInit` via auto-discovery.
@InjectableInit.microPackage()
void initRoveInfrastructureMicroPackage() {}
