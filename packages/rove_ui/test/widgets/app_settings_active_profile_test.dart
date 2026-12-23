import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_ui/src/widgets/form_controls.dart';
import 'package:rove_ui/src/widgets/sidebars/app_settings.dart';

import '../helpers/mock_blocs.dart';
import '../helpers/pump_helpers.dart';

class _MockAppPreferencesCubit extends MockCubit<AppPreferences>
    implements AppPreferencesCubit {}

final _profiles = [
  MachineProfile(
    id: 'a',
    name: 'Machine A',
    controllerAddress: 'ws://machine-a.test:81',
  ),
  MachineProfile(
    id: 'b',
    name: 'Machine B',
    controllerAddress: 'ws://machine-b.test:81',
  ),
];

Future<void> _pump(WidgetTester tester, SystemLifecycleState lifecycle) async {
  final profileBloc = MockProfileManagementBloc();
  whenListen(
    profileBloc,
    const Stream<ProfileManagementState>.empty(),
    initialState: ProfileManagementLoaded(
      profiles: _profiles,
      activeProfile: _profiles.first,
    ),
  );
  final lifecycleCubit = MockSystemLifecycleCubit();
  whenListen(
    lifecycleCubit,
    const Stream<SystemLifecycleState>.empty(),
    initialState: lifecycle,
  );
  final prefs = _MockAppPreferencesCubit();
  when(() => prefs.state).thenReturn(const AppPreferences());
  when(() => prefs.stream).thenAnswer((_) => const Stream.empty());

  await pumpWithProviders(
    tester,
    BlocProvider<AppPreferencesCubit>.value(
      value: prefs,
      child: const AppSettings(),
    ),
    profileBloc: profileBloc,
    lifecycleCubit: lifecycleCubit,
  );
  await tester.pump();
}

/// Whether the active-profile selector takes a selection.
bool _selectorEnabled(WidgetTester tester) =>
    tester
        .widget<DropdownButton<String>>(
          find.byWidgetPredicate(
            (w) => w is DropdownButton<String> && w.value == _profiles.first.id,
          ),
        )
        .onChanged !=
    null;

bool _buttonEnabled(WidgetTester tester, String label) =>
    tester
        .widget<RoveActionButton>(find.widgetWithText(RoveActionButton, label))
        .onPressed !=
    null;

void main() {
  /// @spec §spec:profile-readiness — the binding to a profile is fixed for
  /// the live session, on every surface that changes the active profile
  group('Settings active profile', () {
    testWidgets('can be switched and deleted while disconnected', (
      tester,
    ) async {
      await _pump(tester, disconnectedState());

      expect(_selectorEnabled(tester), isTrue);
      expect(_buttonEnabled(tester, 'Delete'), isTrue);
    });

    final live = {
      'connecting': connectingState(),
      'initializing': initializingState(),
      'operational': operationalIdle(),
    };
    for (final MapEntry(key: phase, value: lifecycle) in live.entries) {
      testWidgets('cannot be switched or deleted while $phase', (tester) async {
        await _pump(tester, lifecycle);

        expect(_selectorEnabled(tester), isFalse);
        expect(_buttonEnabled(tester, 'Delete'), isFalse);
        // The other profile actions leave the active profile as it is.
        expect(_buttonEnabled(tester, 'New'), isTrue);
        expect(_buttonEnabled(tester, 'Copy'), isTrue);
        expect(_buttonEnabled(tester, 'Export'), isTrue);
      });
    }
  });
}
