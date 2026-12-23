import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/services.dart';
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

const _addressA = 'ws://machine-a.test:81';
const _addressB = 'ws://machine-b.test:81';

final _profileA = MachineProfile(
  id: 'a',
  name: 'Machine A',
  controllerAddress: _addressA,
);
final _profileB = MachineProfile(
  id: 'b',
  name: 'Machine B',
  controllerAddress: _addressB,
);

ProfileManagementLoaded _loaded(MachineProfile active) =>
    ProfileManagementLoaded(
      profiles: [
        for (final profile in [_profileA, _profileB])
          profile.id == active.id ? active : profile,
      ],
      activeProfile: active,
    );

/// The Settings sidebar over a profile bloc the test drives.
class _Harness {
  _Harness(this.bloc, this._states, this._events);

  final MockProfileManagementBloc bloc;
  final StreamController<ProfileManagementState> _states;
  final List<ProfileManagementEvent> _events;

  /// Emits [state] as the profile bloc would, and rebuilds the pane.
  Future<void> emit(WidgetTester tester, ProfileManagementState state) async {
    when(() => bloc.state).thenReturn(state);
    _states.add(state);
    await tester.pump();
    await tester.pump();
  }

  /// The profile changes the pane asked the bloc to make, applied to
  /// [profile] in order.
  List<MachineProfile> updatesTo(MachineProfile profile) => [
    for (final event in _events.whereType<ProfileManagementUpdateRequested>())
      if (event.profileId == profile.id) event.change(profile),
  ];
}

Future<_Harness> _pump(WidgetTester tester, MachineProfile active) async {
  final states = StreamController<ProfileManagementState>.broadcast();
  addTearDown(states.close);
  final bloc = MockProfileManagementBloc();
  when(() => bloc.state).thenReturn(_loaded(active));
  when(() => bloc.stream).thenAnswer((_) => states.stream);
  final events = <ProfileManagementEvent>[];
  when(() => bloc.add(any())).thenAnswer((invocation) {
    events.add(invocation.positionalArguments.single as ProfileManagementEvent);
  });

  final prefs = _MockAppPreferencesCubit();
  when(() => prefs.state).thenReturn(const AppPreferences());
  when(() => prefs.stream).thenAnswer((_) => const Stream.empty());

  await pumpWithProviders(
    tester,
    BlocProvider<AppPreferencesCubit>.value(
      value: prefs,
      child: const AppSettings(),
    ),
    profileBloc: bloc,
  );
  await tester.pump();
  return _Harness(bloc, states, events);
}

Finder _field(String label) => find.descendant(
  of: find.widgetWithText(RoveTextField, label),
  matching: find.byType(TextField),
);

String _text(WidgetTester tester, String label) =>
    tester.widget<TextField>(_field(label)).controller!.text;

const _address = 'Controller Address';
const _clearance = 'Clearance Height Offset (mm)';

void main() {
  setUpAll(() {
    registerFallbackValue(const ProfileManagementLoadRequested());
  });

  /// @spec §spec:derived-state — a field shows the profile's value, which
  /// the profile bloc owns
  group('profile text fields', () {
    testWidgets('an edit abandoned with Escape does not outlive a profile '
        'switch', (tester) async {
      final harness = await _pump(tester, _profileA);

      await tester.enterText(_field(_address), 'ws://typed.test:81');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(_text(tester, _address), _addressA);

      await harness.emit(tester, _loaded(_profileB));
      expect(_text(tester, _address), _addressB);

      // Focusing and leaving the field writes nothing to the profile.
      await tester.showKeyboard(_field(_address));
      await tester.pump();
      FocusManager.instance.primaryFocus!.unfocus();
      await tester.pump();
      expect(harness.updatesTo(_profileB), isEmpty);
    });

    testWidgets('an edit in progress does not carry over to the profile '
        'switched to', (tester) async {
      final harness = await _pump(tester, _profileA);

      await tester.enterText(_field(_address), 'ws://typed.test:81');
      await harness.emit(tester, _loaded(_profileB));

      expect(_text(tester, _address), _addressB);
    });

    testWidgets('a value the profile does not take is replaced by the '
        "profile's value on blur", (tester) async {
      final harness = await _pump(
        tester,
        _profileA.copyWith(clearanceHeightOffset: 5.0),
      );

      await tester.enterText(_field(_clearance), 'five');
      FocusManager.instance.primaryFocus!.unfocus();
      await tester.pump();

      // The text parses to no offset, which clears the offset: the pane
      // asks for that, and nothing else.
      expect(harness.updatesTo(_profileA).map((p) => p.clearanceHeightOffset), [
        0.0,
      ]);

      await tester.enterText(_field(_clearance), '05.0');
      FocusManager.instance.primaryFocus!.unfocus();
      await tester.pump();

      // The same offset written another way changes nothing, so the field
      // shows the profile's own text again.
      expect(_text(tester, _clearance), '5.0');
    });

    testWidgets('an unrelated profile change keeps the edit while the '
        'field has focus', (tester) async {
      final harness = await _pump(tester, _profileA);

      await tester.enterText(_field(_address), 'ws://typed.test:81');
      await harness.emit(
        tester,
        _loaded(_profileA.copyWith(detectedBackend: ControllerBackend.grblHal)),
      );
      await harness.emit(tester, _loaded(_profileA.copyWith(name: 'Renamed')));

      expect(_text(tester, _address), 'ws://typed.test:81');
    });

    testWidgets('an unfocused field follows the profile', (tester) async {
      final harness = await _pump(tester, _profileA);

      await tester.enterText(_field(_address), 'ws://typed.test:81');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      await harness.emit(
        tester,
        _loaded(_profileA.copyWith(controllerAddress: _addressB)),
      );

      expect(_text(tester, _address), _addressB);
    });

    testWidgets('leaving a field commits the edit once', (tester) async {
      final harness = await _pump(tester, _profileA);

      await tester.enterText(_field(_address), 'ws://typed.test:81');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();

      expect(harness.updatesTo(_profileA).map((p) => p.controllerAddress), [
        'ws://typed.test:81',
      ]);
    });
  });
}
