import '../entities/connection_state.dart';
import '../entities/machine_status.dart';

/// Brings a newly connected controller to the point where the app can
/// operate it (§spec:backend-seam).
///
/// What that takes differs per backend. grblHAL needs a query sequence
/// for settings, metadata, and build info, sent when the controller
/// accepts it, which may be long after the link opens. LinuxCNC learns
/// everything from its status snapshots and is complete at once. Each backend supplies one
/// initializer; the application selects it by [backend] and never sees
/// the sequence.
abstract interface class ControllerInitializer {
  /// Backend whose connections this initializer serves.
  ControllerBackend get backend;

  /// Start initializing the connected controller.
  ///
  /// [initialStatus] is the machine status the connection handshake
  /// observed.
  ///
  /// The initialization calls [onProgress] each time
  /// [ControllerInitialization.isComplete] or
  /// [ControllerInitialization.isCommandGated] changes after [start]
  /// returns, from the handler of the message that changed it. The
  /// caller reads both values then, so it holds no copy that a timer
  /// would have to refresh (§spec:derived-state).
  ControllerInitialization start({
    required MachineStatus initialStatus,
    required void Function() onProgress,
  });
}

/// One in-progress or finished initialization of a connected controller.
abstract interface class ControllerInitialization {
  /// Whether the controller has reported everything the app needs.
  /// Until it has, the configuration is owed and the features that
  /// depend on it stay unavailable.
  bool get isComplete;

  /// Whether initialization is waiting for the controller to leave a
  /// state that refuses its queries (motion, alarm, door, sleep, hold).
  /// While it waits it reports the state as its own task.
  bool get isCommandGated;

  /// Abandon the initialization and release its resources.
  void dispose();
}
