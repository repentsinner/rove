import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gcode_core/gcode_core.dart' show Point;
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_presentation/rove_presentation.dart';
import 'package:tech_vis_renderer/tech_vis_renderer.dart';

import '../../utils/recorded_sessions.dart';

/// Whether each display marks the position it shows as a last known one.
typedef _Marked = ({bool dro, bool statusPanel, bool tool});

const _Marked _allMarked = (dro: true, statusPanel: true, tool: true);
const _Marked _noneMarked = (dro: false, statusPanel: false, tool: false);

/// @spec §spec:status-report-watchdog — when status reports stop on an open
/// link, the DRO, the Status panel and the 3D view mark their position
/// together, keep showing it, and recover together on the next report.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final session in recordedSessions) {
    test('a stall on the ${session.name} link marks every position display, '
        'and the next report clears them', () async {
      final documents = Directory.systemTemp.createTempSync('overdue');
      addTearDown(() => documents.deleteSync(recursive: true));
      var now = DateTime(2026);
      final bench = await SessionBench.start(
        session,
        documents,
        clock: () => now,
      );
      final app = bench.app;
      final scene = app.getIt<SceneManager>();
      final panel = app.getIt<MachineStatePanelCubit>()..setStatusVisible(true);

      CalloutElement callout() => scene.sceneDescription.toolCategory!.elements
          .whereType<CalloutElement>()
          .single;
      _Marked marked() => (
        dro: app.getIt<DROViewCubit>().state.reportsOverdue,
        statusPanel: panel.state.statusItems
            .firstWhere((item) => item.title == 'Machine X')
            .isOverdue,
        tool: callout().opacity < 1,
      );
      Point? position() => app.getIt<DROViewCubit>().state.machinePosition;

      await bench.open();
      expect(marked(), _noneMarked);
      final last = position();
      expect(last, isNotNull);

      // The controller falls silent with the link open.
      app.socket.peerAnswers = false;
      now = now.add(const Duration(milliseconds: 100));
      await app.waitFor(
        (_) => marked() != _noneMarked,
        'a display to mark its position',
      );
      expect(marked(), _allMarked);
      expect(position(), last);
      expect(
        app.tasks.getCurrentUserTasks().map((task) => task.id),
        isNot(contains(UserTaskIds.transportStale)),
      );

      app.socket.peerAnswers = true;
      await app.waitFor(
        (_) => marked() != _allMarked,
        'a display to clear its mark',
      );
      expect(marked(), _noneMarked);
    });
  }
}
