import 'package:injectable/injectable.dart';

// ignore: unused_import
import 'injection.module.dart';

/// Micro-package DI entry point for rove_presentation.
///
/// The root app's `@InjectableInit` lists the generated
/// [RovePresentationPackageModule] after the application module, whose
/// cubits the view models read.
@InjectableInit.microPackage()
void initRovePresentationMicroPackage() {}
