import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_ui/src/widgets/panels/log_output_panel.dart';
import 'package:workbench_shell/workbench_shell.dart';

class _FakeLogBuffer implements LogBuffer {
  final StreamController<LogMessage> controller =
      StreamController<LogMessage>.broadcast();

  int historyReads = 0;

  @override
  List<LogMessage> get history {
    historyReads++;
    return const [];
  }

  @override
  Stream<LogMessage> get stream => controller.stream;

  @override
  void clear() {}

  Future<void> dispose() => controller.close();
}

/// @spec §spec:layered-design — the Output panel reads the log through
/// the LogBuffer port; it does not know what collects the log.
void main() {
  testWidgets('reads its lines from the provided log buffer', (tester) async {
    final buffer = _FakeLogBuffer();
    addTearDown(buffer.dispose);
    final theme = WorkbenchTheme.fromVscodeColorMap(
      const VscodeColorMap(name: 'Test', baseType: 'vs-dark', colors: {}),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(extensions: <ThemeExtension>[theme]),
        home: RepositoryProvider<LogBuffer>.value(
          value: buffer,
          child: const Scaffold(body: LogOutputPanel()),
        ),
      ),
    );
    await tester.pump();

    // The panel took its initial lines and its live stream from the port.
    expect(buffer.historyReads, greaterThan(0));
    expect(buffer.controller.hasListener, isTrue);
    expect(find.text('No log messages'), findsOneWidget);
  });
}
