import 'package:rove_lint_shapes/rove_lint_shapes.dart';
import 'package:test/test.dart';

/// The shapes found in [source], by shape.
Map<DerivedStateShape, int> _counts(String source) {
  final counts = {for (final shape in DerivedStateShape.values) shape: 0};
  for (final site in findDerivedStateShapes(source, path: 'sample.dart')) {
    counts[site.shape] = counts[site.shape]! + 1;
  }

  return counts;
}

int _count(String source, DerivedStateShape shape) => _counts(source)[shape]!;

void main() {
  /// @spec §spec:derived-state-ratchet — each counted shape is matched in source, and a marked site is not
  group('Derived-state shapes', () {
    group('subscription field assignment', () {
      const shape = DerivedStateShape.subscriptionFieldAssignment;

      test('counts a field assigned in a listen callback', () {
        const source = '''
class Holder {
  int _value = 0;
  void start(Stream<int> s) {
    s.listen((v) {
      _value = v;
    });
  }
}
''';
        expect(_count(source, shape), 1);
      });

      test('counts a this-qualified and an indexed field assignment', () {
        const source = '''
class Holder {
  int value = 0;
  final Map<int, int> _byKey = {};
  void start(Stream<int> s) {
    s.listen((v) => this.value = v);
    s.listen((v) { _byKey[v] = v; });
  }
}
''';
        expect(_count(source, shape), 2);
      });

      test('counts a field assigned in a method torn off into listen', () {
        const source = '''
class Holder {
  int _value = 0;
  void start(Stream<int> s) {
    s.listen(_onValue);
  }
  void _onValue(int v) {
    _value = v;
  }
}
''';
        expect(_count(source, shape), 1);
      });

      test('ignores a local assignment and an assignment outside listen', () {
        const source = '''
class Holder {
  int _value = 0;
  void start(Stream<int> s) {
    _value = 1;
    s.listen((v) {
      var local = v;
      local = v + 1;
    });
  }
}
''';
        expect(_count(source, shape), 0);
      });

      test('ignores a site marked with the fact its component owns', () {
        const source = '''
class Holder {
  int _bytesInFlight = 0;
  void start(Stream<int> s) {
    s.listen((v) {
      // owns: bytes this sender has in flight
      _bytesInFlight = v;
    });
  }
}
''';
        expect(_count(source, shape), 0);
      });
    });

    group('foreign reset', () {
      const shape = DerivedStateShape.foreignReset;

      test('counts a clear or reset call on another component', () {
        const source = '''
class Reporter {
  void go() {
    _userTasksRepository.clearUserTasksBySource(source);
    sceneManager.reset();
  }
}
''';
        expect(_count(source, shape), 2);
      });

      test('counts a reset request added to another bloc', () {
        const source = '''
class Panel {
  void go() {
    _executionBloc.add(ProgramExecutionReset());
    context.read<FileManagementBloc>().add(const FileManagementClearSelection());
  }
}
''';
        expect(_count(source, shape), 2);
      });

      test('ignores a collection clear and a text controller clear', () {
        const source = '''
class Holder {
  void go() {
    _pending.clear();
    _textController.clear();
    clearanceRoute.run();
  }
}
''';
        expect(_count(source, shape), 0);
      });
    });

    group('unsubscribed read in build', () {
      const shape = DerivedStateShape.unsubscribedBuildRead;

      test('counts context.read and Provider.of in build', () {
        const source = '''
class Panel {
  Widget build(BuildContext context) {
    final state = context.read<RunCubit>().state;
    final other = BlocProvider.of<OtherBloc>(context).state;
    return Text('\$state \$other');
  }
}
''';
        expect(_count(source, shape), 2);
      });

      test('ignores a read that takes the instance to subscribe or send', () {
        const source = '''
class Panel {
  Widget build(BuildContext context) {
    final jogging = context.read<JoggingBloc>();
    final logs = context.read<LogBuffer>().stream;
    return StreamBuilder(stream: jogging.changes, initialData: logs);
  }
}
''';
        expect(_count(source, shape), 0);
      });

      test('ignores a read inside a callback and a listening of', () {
        const source = '''
class Panel {
  Widget build(BuildContext context) {
    final theme = Provider.of<Theme>(context, listen: true);
    return Button(onPressed: () => context.read<RunCubit>().start());
  }
  void other(BuildContext context) => context.read<RunCubit>();
}
''';
        expect(_count(source, shape), 0);
      });
    });

    group('ignoring rebuild filter', () {
      const shape = DerivedStateShape.ignoringRebuildFilter;

      test('counts a filter that reads neither state', () {
        const source = '''
final a = BlocBuilder<A, S>(buildWhen: (_, __) => false, builder: b);
final b = BlocListener<A, S>(listenWhen: (previous, current) => true, listener: l);
''';
        expect(_count(source, shape), 2);
      });

      test('ignores a filter that compares the states', () {
        const source = '''
final a = BlocBuilder<A, S>(
  buildWhen: (previous, current) => previous.line != current.line,
  builder: b,
);
''';
        expect(_count(source, shape), 0);
      });
    });

    group('self-reset request', () {
      const shape = DerivedStateShape.selfResetRequest;

      test('counts a reset, clear or acknowledge event class', () {
        const source = '''
class ProgramExecutionReset extends ProgramExecutionEvent {}
class PerformanceMonitoringClearRequested extends PerformanceMonitoringEvent {}
class AlarmAcknowledged implements MachineEvent {}
''';
        // "Acknowledged" is a report that something happened, not a
        // request, so only the first two count.
        expect(_count(source, shape), 2);
      });

      test('counts a public reset method on a cubit or bloc', () {
        const source = '''
class SettingsCubit extends Cubit<SettingsState> {
  void clearError() => emit(state);
  void resetToDefaults() {}
  void _resetInternal() {}
  void apply() {}
}
''';
        expect(_count(source, shape), 2);
      });

      test('a mark above a documented declaration takes it out', () {
        const source = '''
/// Clears the selection.
// owns: the selected program, which the operator owns
final class FileClearSelection extends FileEvent {}
''';
        expect(_count(source, shape), 0);
      });

      test('ignores a past-tense event and a result named for clearing', () {
        const source = '''
class ConsoleHistoryCleared extends ConsoleEvent {}
class ClearAllFilesResult {}
class ClearanceRouteExecutionUseCase {}
''';
        expect(_count(source, shape), 0);
      });
    });

    group('outcome field in a state', () {
      const shape = DerivedStateShape.outcomeField;

      test('counts error, message, result and last-attempt fields', () {
        const source = '''
class SettingsState {
  final String? errorMessage;
  final String? inputResult;
  final bool lastAttemptTimedOut;
  final Failure? failure;
  final int line;
  static const String defaultMessage = '';
}
''';
        expect(_count(source, shape), 4);
      });

      test('counts a field on a subclass of a state', () {
        const source = '''
final class SettingsLoaded extends SettingsState {
  final String? errorMessage;
}
''';
        expect(_count(source, shape), 1);
      });

      test('ignores the same names outside a state class', () {
        const source = '''
class Formatter {
  final String? errorMessage;
}
''';
        expect(_count(source, shape), 0);
      });
    });

    group('side-channel event write', () {
      const shape = DerivedStateShape.sideChannelEventWrite;

      test('counts a reported task and a shown toast', () {
        const source = '''
class Reporter {
  void go(BuildContext context) {
    _userTasksRepository.reportUserTask(task);
    context.read<NotificationService>().show(notice);
    _notifications.show(notice);
  }
}
''';
        expect(_count(source, shape), 3);
      });

      test('ignores replacing condition tasks and showing a dialog', () {
        const source = '''
class Reporter {
  void go() {
    _userTasksRepository.replaceConditionTasks(source, tasks);
    _menu.show();
  }
}
''';
        expect(_count(source, shape), 0);
      });
    });

    test('a site records its file and line', () {
      const source = '''
class Holder {
  void go() {
    sceneManager.reset();
  }
}
''';
      final sites = findDerivedStateShapes(source, path: 'lib/holder.dart');
      expect(sites.single.toString(), 'lib/holder.dart:3 foreign_reset');
    });

    test('a site records the source range a diagnostic marks', () {
      const source = '''
class Holder {
  void go() {
    sceneManager.reset();
  }
}
''';
      final site = findDerivedStateShapes(source, path: 'h.dart').single;
      expect(
        source.substring(site.offset, site.offset + site.length),
        'sceneManager.reset()',
      );
    });

    test('a shape names its metric in the baseline', () {
      expect(
        DerivedStateShape.outcomeField.baselineKey,
        'derived_state.outcome_field',
      );
    });
  });

  group('Derived-state scan scope', () {
    test('covers hand-written library code of the scanned packages', () {
      expect(isDerivedStateScanned('rove_ui', 'lib/src/panel.dart'), isTrue);
    });

    test('leaves out other packages, tests and generated code', () {
      expect(isDerivedStateScanned('rove_domain', 'lib/a.dart'), isFalse);
      expect(isDerivedStateScanned('rove_ui', 'test/a_test.dart'), isFalse);
      expect(isDerivedStateScanned('rove_ui', 'lib/a.g.dart'), isFalse);
      expect(isDerivedStateScanned('rove_ui', 'lib/a.pbenum.dart'), isFalse);
      expect(isDerivedStateScanned('rove_ui', 'lib/notes.md'), isFalse);
    });
  });

  group('Count baseline format', () {
    test('reads metric and count pairs, skipping comments', () {
      expect(parseCountBaseline('# budgets\na.b 3 # trailing\n\nc 0\n'), {
        'a.b': 3,
        'c': 0,
      });
    });

    test('refuses a line that is not a metric and a count', () {
      expect(() => parseCountBaseline('a.b\n'), throwsFormatException);
      expect(() => parseCountBaseline('a.b x\n'), throwsFormatException);
    });
  });
}
