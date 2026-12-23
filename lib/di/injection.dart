import 'package:flutter/widgets.dart' show Widget;
import 'package:get_it/get_it.dart';
import 'package:injectable/injectable.dart';
import 'package:meta/meta.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_infrastructure/rove_infrastructure.dart';
import 'package:rove_presentation/rove_presentation.dart';
import 'package:rove_rendering/rove_rendering.dart'
    show ThermionBackend, ThermionLabelTextResolver, loadBundledMaterial;
import 'package:rove_ui/rove_ui.dart';

import '../desktop_window_attention.dart';
import 'injection.config.dart';

/// Global service locator instance
final getIt = GetIt.instance;

/// Initialize dependency injection for the open (community) edition.
///
/// Micro-package modules from rove_application and rove_infrastructure are
/// declared in [InjectableInit.externalPackageModulesBefore]. They are not
/// auto-discovered: injectable dropped that behaviour, and an undeclared
/// module is silently omitted from the generated initializer rather than
/// reported, leaving the app with no registrations at all. All singletons use
/// lazy registration so cross-module dependency order is irrelevant at init
/// time; the listed order matches the generated init order.
///
/// Abstract bindings whose concrete can differ between editions are bound
/// here in the composition root, not in `DomainModule`, so a pro edition can
/// extend this from its own shell. See SPEC §spec:route-construction-service.
///
/// The UI extension [SlotRegistry] (§spec:extension-model) follows the
/// same edition-differing pattern: the open shell binds an empty rove
/// registry. The registry type is rove-owned (`rove_ui`), so
/// `rove_application` no longer references it.
///
/// BLoCs that create timers in their constructors are pre-resolved here
/// so their lifecycle matches the old eager-singleton behavior. This
/// prevents test frameworks from catching their timers as "pending"
/// when the BLoCs are lazily created mid-test.
///
/// [bindLinks] replaces the bindings that reach the controller, the
/// WebSocket transport and the program upload's HTTP data plane, so a test
/// runs the whole graph over a scripted link (§spec:derived-state Testing).
/// It runs before anything resolves, so every component shares what it
/// binds.
@InjectableInit(
  externalPackageModulesBefore: [
    ExternalModule(RoveInfrastructurePackageModule),
    ExternalModule(RoveApplicationPackageModule),
    ExternalModule(RovePresentationPackageModule),
  ],
)
Future<void> configureOpenDependencies({
  @visibleForTesting void Function(GetIt getIt)? bindLinks,
}) async {
  // The label text resolver sets scene labels in the renderer's typeface
  // and rasterizes them for the renderer, in the visualizer theme the app
  // sets on it. The scene manager composes labels before any backend
  // exists, so the resolver is bound on its own and the backend shares it.
  final labelText = ThermionLabelTextResolver();
  getIt
    ..registerSingleton<LabelTextResolver>(labelText)
    ..registerSingleton<ThermionLabelTextResolver>(labelText);

  // init() returns GetIt for fluent chaining — we already hold the instance.
  // ignore: avoid-ignoring-return-values
  await getIt.init();

  bindLinks?.call(getIt);

  // Edition-specific abstract bindings. The open shell binds the
  // default sharp-route builder.
  getIt.registerLazySingleton<RouteBuilder>(() => getIt<DefaultRouteBuilder>());

  // The scene renderer. Bound here so the infrastructure layer carries no
  // dependency on the rendering engine; a shell picks its own backend.
  // The concrete binding gives the app shell the backend's view widget,
  // which the interface leaves out (§spec:renderer-interface).
  getIt
    ..registerLazySingleton<ThermionBackend>(
      () =>
          ThermionBackend(loadAsset: loadBundledMaterial, labelText: labelText),
    )
    ..registerLazySingleton<CncSceneRendererBackend>(
      () => getIt<ThermionBackend>(),
    );

  // The open edition registers no slot overrides; the UI renders its
  // defaults.
  getIt.registerLazySingleton<SlotRegistry>(() => const SlotRegistry.empty());

  // Workbench notification service (§spec:notification-center). Single
  // shared instance: the host widget mounted inside WorkbenchLayout
  // subscribes once; call sites post via context.read<NotificationService>.
  // Bound here, not in rove_application, so the application layer carries
  // no dependency on the chrome (§spec:package-boundary-enforcement).
  getIt.registerLazySingleton<NotificationService>(() => NotificationService());

  // Draws the operator to the app while its window is behind
  // (§spec:event-journal). Bound here: only the shell knows the window.
  getIt.registerLazySingleton<WindowAttention>(DesktopWindowAttention.new);

  // The save dialog an export hands its document to (§spec:derived-state).
  // Bound here: the dialog belongs to the UI layer.
  getIt.registerLazySingleton<ProfileDocumentSaver>(
    () => const DialogProfileDocumentSaver(),
  );

  // Pre-resolve timer-creating BLoCs so they exist before any test scope.
  // ignore: avoid-ignoring-return-values
  getIt<PerformanceMonitoringBloc>();
  // ignore: avoid-ignoring-return-values
  getIt<ProfileManagementBloc>();

  // The setup task reporter derives its tasks from the moment it exists,
  // and no widget or bloc depends on it, so nothing else creates it.
  // ignore: avoid-ignoring-return-values
  getIt<MachineSetupTaskReporter>();
}

// ignore: unused-code
/// Reset dependencies (for testing)
void resetDependencies() {
  getIt.reset();
}

// The shell receives this as a ValueGetter<Widget> factory, so it is a
// binding, not a build helper that should be a widget class.
// ignore: avoid-returning-widgets
/// Builds the view of the renderer bound as [CncSceneRendererBackend].
///
/// The binding above names the engine, so the view comes from here too and
/// the rest of the shell names no engine (§spec:renderer-interface).
Widget buildRendererView() => getIt<ThermionBackend>().buildWidget();
