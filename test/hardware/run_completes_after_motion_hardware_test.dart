// The test homes the machine before and after it runs.
@Timeout(Duration(minutes: 10))
@Tags(['hardware'])
library;

import 'dart:async';

import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

import '../utils/test_mocks.dart';
import 'controller_test_fixture.dart';
import 'live_app_stack.dart';

/// Two short moves that end where they began. The controller reads both
/// lines in one pass and answers them before the machine moves.
const String _program = 'G91 G1 X-1 F600\nG1 X1';
const int _programLines = 2;

/// How many times the program runs.
const int _runs = 40;

const Duration _runTimeout = Duration(seconds: 20);
const Duration _controllerSettle = Duration(milliseconds: 500);

/// How long after a run completes the controller's reports are read for
/// motion the run should have waited out.
const Duration _afterCompletion = Duration(milliseconds: 300);

/// How long the test waits for a report before it asks again. It asks as
/// soon as the last report arrives, so that a report falls between the
/// last reply and the start of motion as often as the controller allows.
/// Asking on a timer instead outruns a slow controller: the requests queue
/// ahead of the program's lines, and the run waits behind them.
const Duration _statusRequestRetry = Duration(milliseconds: 100);

/// The real-time byte that asks for a status report.
const int _statusRequest = 0x3F;

/// How many of a run's last messages before it was shown complete a
/// failure prints.
const int _transcriptBeforeCompletion = 60;

/// What the controller wrote during one run, in the order it wrote it.
class _RunObservation {
  int programReplies = 0;

  /// Whether the run was shown complete.
  bool get completed => _completedAt != null;

  /// Every message of the run with the time it arrived since the run
  /// began and the origin of the line it answered, and how many had
  /// arrived when the run was shown complete.
  final List<String> _transcript = [];
  final Stopwatch _sinceStart = Stopwatch()..start();
  int? _completedAt;

  void showComplete() => _completedAt ??= _transcript.length;

  /// The messages around the moment the run was shown complete: what the
  /// app held when it judged the machine at rest.
  String get aroundCompletion {
    final at = _completedAt ?? _transcript.length;
    final from = at > _transcriptBeforeCompletion
        ? at - _transcriptBeforeCompletion
        : 0;

    return [
      ..._transcript.sublist(from, at),
      '--- shown complete ---',
      ..._transcript.skip(at).take(_transcriptBeforeCompletion),
    ].join('\n');
  }

  bool sawMotion = false;

  /// An idle report followed the last reply and motion followed that
  /// report: the report was written before the planned motion began.
  bool idleBeforeMotion = false;
  bool _idleAfterLastReply = false;

  /// Reports of motion that arrived after the run was shown complete.
  final List<String> motionAfterCompletion = [];

  void message(ControllerMessage message) {
    if (message.answeredOrigin == MessageOrigin.program) programReplies++;
    final content = message.content;
    _transcript.add(
      '${_sinceStart.elapsedMicroseconds}us '
      '${message.answeredOrigin?.name ?? '-'} $content',
    );
    if (!content.startsWith('<')) return;
    final moving = content.startsWith('<Run');
    if (moving) sawMotion = true;
    if (completed && moving) motionAfterCompletion.add(content);
    if (programReplies < _programLines) return;
    if (content.startsWith('<Idle') && !sawMotion) _idleAfterLastReply = true;
    if (moving && _idleAfterLastReply) idleBeforeMotion = true;
  }
}

/// @spec §spec:program-execution — a sender-paced run on a live grblHAL
/// controller is never shown complete while the controller's own reports
/// still show its motion. The real application stack runs a program the
/// controller answers whole before the machine moves.
void main() {
  if (controllerUrl.isEmpty) {
    print('GRBLHAL_URL not set — skipping hardware tests.');
    return;
  }

  setUpAll(RealConnectionStack.registerFallbacks);

  LiveApp? app;

  tearDown(() async {
    // The controller is put back even when the app fails to let go: the
    // program leaves it in relative mode.
    try {
      await app?.dispose();
    } finally {
      app = null;
      await Future<void>.delayed(_controllerSettle);
      final fixture = ControllerTestFixture(controllerUrl);
      try {
        await fixture.connect();
        await fixture.reset();
        await fixture.tearDown();
      } on Object catch (error) {
        // Unreachable: the test was skipped for the same reason.
        if (!ControllerTestFixture.isUnreachable(error)) rethrow;
      }
    }
  });

  test('a program answered before the machine moves is never shown complete '
      'while the controller still reports its motion', () async {
    final fixture = ControllerTestFixture(controllerUrl);
    try {
      await fixture.connect();
    } on Object catch (error) {
      if (!ControllerTestFixture.isUnreachable(error)) rethrow;
      markTestSkipped('Controller unreachable');
      return;
    }
    await fixture.reset();
    await fixture.disconnect();

    final live = app = LiveApp(program: _program, filename: 'two_moves.nc');
    var observation = _RunObservation();
    Timer? retry;
    void requestStatus() {
      retry?.cancel();
      live.sendRealtime(_statusRequest);
      retry = Timer(_statusRequestRetry, requestStatus);
    }

    final messages = live.repository.messageStream.listen((message) {
      observation.message(message);
      if (retry != null && message.content.startsWith('<')) requestStatus();
    });
    final states = live.stack.bloc.stream.listen((state) {
      if (state is ProgramExecutionCompleted) observation.showComplete();
    });
    await live.connect();
    requestStatus();

    var windows = 0;
    var runsWithMotionSeen = 0;
    try {
      for (var run = 1; run <= _runs; run++) {
        await live.awaitReady();
        final thisRun = observation = _RunObservation();
        live.stack.bloc.add(const ProgramExecutionStartRequested());
        await until(() => live.runEnd != null, _runTimeout, 'run $run to end');
        expect(
          live.runEnd,
          isA<ProgramExecutionCompleted>(),
          reason: 'run $run',
        );
        await Future<void>.delayed(_afterCompletion);

        expect(
          thisRun.motionAfterCompletion,
          isEmpty,
          reason:
              'run $run was shown complete and the controller then '
              'reported motion:\n${thisRun.aroundCompletion}',
        );
        if (thisRun.idleBeforeMotion) windows++;
        if (thisRun.sawMotion) runsWithMotionSeen++;
      }
    } finally {
      await messages.cancel();
      retry?.cancel();
      await states.cancel();
    }

    print(
      'Runs: $_runs. Motion reported in $runsWithMotionSeen. An idle report '
      'after the last reply and before the motion: $windows.',
    );
    // A run whose motion no report showed proves nothing either way.
    expect(runsWithMotionSeen, greaterThan(0));
  });
}
