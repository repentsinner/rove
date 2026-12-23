import 'package:gcode_core/gcode_core.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

/// @spec §spec:derived-state, §spec:layered-design — the jogging state is
/// a function of the facts, called here with no bloc constructed.
void main() {
  final settings = JogSettings.defaultSettings.copyWith(
    selectedDistance: Distance.mm(10),
  );

  group('JoggingState.forFacts', () {
    test('is disabled off an operational lifecycle, jog or no jog', () {
      for (final lifecycle in [
        SystemLifecycle.disconnected(),
        SystemLifecycle.connecting(),
        SystemLifecycle.initializing(),
      ]) {
        for (final jogActive in [false, true]) {
          expect(
            JoggingState.forFacts(
              lifecycle,
              jogActive: jogActive,
              settings: settings,
            ),
            JoggingDisabled(settings: settings),
            reason: '$lifecycle, jog active $jogActive',
          );
        }
      }
    });

    test('is active on an operational lifecycle while a jog is active', () {
      expect(
        JoggingState.forFacts(
          SystemLifecycle.operational(),
          jogActive: true,
          settings: settings,
        ),
        JoggingActive(settings: settings),
      );
    });

    test('is ready on an operational lifecycle with no jog', () {
      expect(
        JoggingState.forFacts(
          SystemLifecycle.operational(),
          jogActive: false,
          settings: settings,
        ),
        JoggingReady(settings: settings),
      );
    });

    test('carries the settings given, not the defaults', () {
      expect(
        JoggingState.forFacts(
          SystemLifecycle.operational(),
          jogActive: false,
          settings: settings,
        ),
        isNot(JoggingReady(settings: JogSettings.defaultSettings)),
      );
    });
  });

  group('JogSettings.defaultSettings', () {
    test('is step mode, a 1 mm step on every axis, at full rate', () {
      expect(
        JogSettings.defaultSettings,
        JogSettings(
          selectedDistance: Distance.mm(1),
          selectedZDistance: Distance.mm(1),
          selectedRatePercent: 1,
          mode: JogMode.discrete,
        ),
      );
    });
  });
}
