import 'package:cnc_machine_domain/cnc_machine_domain.dart'
    show
        ActivityChecking,
        ActivityExecuting,
        ActivityHolding,
        ActivityHoming,
        ActivityJogging,
        ActivityState,
        ActivityToolChanging,
        SafetyAlarm,
        SafetyDoor,
        SafetyEStop,
        SafetySleep,
        SafetyState;
import 'package:material_ui/material_ui.dart';

/// Factory for creating appropriate status color providers
class StatusColorProviders {
  /// Get the appropriate color provider based on detected plugins
  static StatusColorProvider getProviderForPlugins(List<String> plugins) {
    // Check for Sienci Indicator Lights plugin
    final hasSienciPlugin = plugins.any(
      (plugin) =>
          plugin.toLowerCase().contains('sienci') &&
          plugin.toLowerCase().contains('indicator'),
    );

    if (hasSienciPlugin) {
      return SienciStatusColorProvider();
    }

    // Default fallback
    return DefaultStatusColorProvider();
  }

  /// Get all available providers (useful for settings/preferences UI)
  static List<StatusColorProvider> getAllProviders() {
    return [DefaultStatusColorProvider(), SienciStatusColorProvider()];
  }
}

/// Abstract interface for providing status colors
abstract class StatusColorProvider {
  /// Get the color for decomposed machine state.
  Color getColorForDecomposedState(
    SafetyState? safety,
    ActivityState? activity,
  );

  /// Get a descriptive name for this color provider
  String get providerName;
}

/// Default status colors for general use
class DefaultStatusColorProvider implements StatusColorProvider {
  @override
  String get providerName => 'Default';

  @override
  Color getColorForDecomposedState(
    SafetyState? safety,
    ActivityState? activity,
  ) {
    // Safety conditions take precedence.
    if (safety is SafetyAlarm || safety is SafetyEStop) return Colors.red;
    if (safety is SafetyDoor) return Colors.yellow;
    if (safety is SafetySleep) return Colors.grey;

    return switch (activity) {
      ActivityExecuting() => Colors.blue,
      ActivityJogging() => Colors.lightBlue,
      ActivityHoming() => Colors.purple,
      ActivityHolding() => Colors.orange,
      ActivityChecking() => Colors.cyan,
      ActivityToolChanging() => Colors.purple,
      _ => Colors.green, // idle, waiting, null
    };
  }
}

/// Sienci Indicator Lights plugin color mapping
/// Based on the official Sienci LED color specifications
class SienciStatusColorProvider implements StatusColorProvider {
  @override
  String get providerName => 'Sienci LED';

  @override
  Color getColorForDecomposedState(
    SafetyState? safety,
    ActivityState? activity,
  ) {
    if (safety is SafetyAlarm || safety is SafetyEStop) {
      return const Color.fromRGBO(255, 0, 0, 1.0); // Red
    }
    if (safety is SafetyDoor) {
      return const Color.fromRGBO(255, 255, 0, 1.0); // Yellow
    }
    if (safety is SafetySleep) {
      return const Color.fromRGBO(127, 127, 127, 1.0); // Grey
    }

    return switch (activity) {
      ActivityExecuting() ||
      ActivityJogging() => const Color.fromRGBO(0, 255, 0, 1.0), // Green
      ActivityHoming() ||
      ActivityChecking() => const Color.fromRGBO(0, 0, 255, 1.0), // Blue
      ActivityHolding() => const Color.fromRGBO(255, 255, 0, 1.0), // Yellow
      ActivityToolChanging() => const Color.fromRGBO(
        255,
        0,
        255,
        1.0,
      ), // Magenta
      _ => const Color.fromRGBO(255, 255, 255, 1.0), // White (idle)
    };
  }
}
