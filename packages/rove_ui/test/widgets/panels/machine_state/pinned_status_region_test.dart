import 'dart:async';

import 'package:cnc_machine_domain/testing.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_presentation/rove_presentation.dart';
import 'package:rove_ui/rove_ui.dart';
import 'package:rove_ui/src/widgets/panels/machine_state/pinned_status_region.dart';

import '../../../helpers/pump_helpers.dart';

class _MockProfileRepository extends Mock implements ProfileRepository {}

class _FakeRepo implements AppPreferencesRepository {
  AppPreferences stored = const AppPreferences();
  @override
  Future<AppPreferences> load() async => stored;
  @override
  Future<void> save(AppPreferences preferences) async => stored = preferences;
}

/// A [MessageDistributor] exposing only the pinned-sample stream; the
/// [PinnedSamplesCubit] consumes nothing else. The stream is supplied by the
/// test (empty by default, or a controller the test owns and closes).
class _FakeDistributor implements MessageDistributor {
  _FakeDistributor([this._stream = const Stream.empty()]);

  final Stream<Map<String, String>> _stream;

  @override
  Stream<Map<String, String>> get pinnedSampleUpdates => _stream;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _items = [
  HierarchicalItem.section(level: 0, title: 'Realtime Status'),
  HierarchicalItem.section(level: 1, title: 'Position'),
  HierarchicalItem.leaf(level: 2, title: 'X', value: '10.000'),
  HierarchicalItem.leaf(level: 2, title: 'Y', value: '20.000'),
  HierarchicalItem.section(level: 0, title: 'Pins & Signals'),
  HierarchicalItem.section(level: 1, title: 'joint'),
  HierarchicalItem.section(level: 2, title: '0'),
  HierarchicalItem.leaf(
    level: 3,
    title: 'pos-fb',
    value: '1.000',
    annotation: (direction: 'in', type: 'float'),
    kind: IntrospectionKind.pin,
  ),
];

Future<PinnedStatusItemsCubit> _cubit(
  WidgetTester tester,
  AppPreferences seed,
) async {
  final repo = _FakeRepo()..stored = seed;
  late PinnedStatusItemsCubit cubit;
  // Let AppPreferencesCubit's async _load() complete before the region
  // resolves pins, using the tester's real async zone.
  await tester.runAsync(() async {
    final prefs = AppPreferencesCubit(repo);
    await Future<void>.delayed(Duration.zero);
    final profiles = _MockProfileRepository();
    when(() => profiles.activeProfile).thenReturn(
      MachineProfile(
        id: 'shapeoko',
        name: 'Shapeoko',
        controllerAddress: 'controller.invalid',
      ),
    );
    when(
      () => profiles.activeProfileStream,
    ).thenAnswer((_) => const Stream.empty());
    cubit = PinnedStatusItemsCubit(
      preferencesCubit: prefs,
      halNamesProvider: PinnedHalNamesProvider(),
      profileRepository: profiles,
    );
  });
  return cubit;
}

Widget _harness(
  PinnedStatusItemsCubit cubit, {
  PinnedSamplesCubit? samples,
  List<HierarchicalItem> items = _items,
}) {
  final styles = MachineStateTextStyles(defaultTestWorkbenchTheme);
  return MaterialApp(
    theme: ThemeData(
      extensions: <ThemeExtension>[
        defaultTestWorkbenchTheme,
        RoveDomainTheme.defaults(),
      ],
    ),
    home: Scaffold(
      body: MultiBlocProvider(
        providers: [
          BlocProvider.value(value: cubit),
          BlocProvider.value(
            value:
                samples ??
                PinnedSamplesCubit(
                  _FakeDistributor(),
                  FakeConnectionStateProvider.opened(),
                ),
          ),
        ],
        child: PinnedStatusRegion(
          items: items,
          styles: styles,
          keyColumnWidth: 120,
          columns: (value: 60, direction: 40),
        ),
      ),
    ),
  );
}

void main() {
  /// @spec §spec:status-report-watchdog — a last known value draws faded,
  /// in place
  testWidgets('an overdue value fades and keeps its place', (tester) async {
    final cubit = await _cubit(
      tester,
      const AppPreferences().copyWith(
        pinnedItemKeys: {
          'Shapeoko': ['Realtime Status/Position/X'],
        },
      ),
    );
    addTearDown(cubit.close);
    final value = find.text('10.000');
    double alpha() => tester.widget<Text>(value).style!.color!.a;

    await tester.pumpWidget(_harness(cubit));
    final live = alpha();
    final place = tester.getRect(value);

    await tester.pumpWidget(
      _harness(cubit, items: [for (final item in _items) item.asOverdue()]),
    );
    expect(alpha(), lessThan(live));
    expect(alpha(), greaterThan(0));
    expect(tester.getRect(value), place);
  });

  testWidgets('renders nothing when no pins', (tester) async {
    final cubit = await _cubit(tester, const AppPreferences());
    await tester.pumpWidget(_harness(cubit));
    expect(find.byType(ReorderableListView), findsNothing);
    await cubit.close();
  });

  testWidgets('renders a pinned row with live label and value', (tester) async {
    final cubit = await _cubit(
      tester,
      const AppPreferences().copyWith(
        pinnedItemKeys: {
          'Shapeoko': ['Realtime Status/Position/X'],
        },
      ),
    );
    await tester.pumpWidget(_harness(cubit));
    expect(find.byType(ReorderableListView), findsOneWidget);
    expect(find.text('Position.X'), findsOneWidget);
    expect(find.text('10.000'), findsOneWidget);
    await cubit.close();
  });

  testWidgets('drag handle and unpin reveal only on hover', (tester) async {
    final cubit = await _cubit(
      tester,
      const AppPreferences().copyWith(
        pinnedItemKeys: {
          'Shapeoko': ['Realtime Status/Position/X'],
        },
      ),
    );
    await tester.pumpWidget(_harness(cubit));

    // At rest the value is shown but no affordances.
    expect(find.text('Position.X'), findsOneWidget);
    expect(find.byIcon(Icons.drag_handle), findsNothing);
    expect(find.byIcon(Icons.push_pin), findsNothing);

    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: Offset.zero);
    addTearDown(gesture.removePointer);
    await gesture.moveTo(tester.getCenter(find.text('Position.X')));
    await tester.pumpAndSettle();

    // Hover reveals both affordances.
    expect(find.byIcon(Icons.drag_handle), findsOneWidget);
    expect(find.byIcon(Icons.push_pin), findsOneWidget);
    await cubit.close();
  });

  testWidgets('unpin removes the row from the region', (tester) async {
    final cubit = await _cubit(
      tester,
      const AppPreferences().copyWith(
        pinnedItemKeys: {
          'Shapeoko': ['Realtime Status/Position/X'],
        },
      ),
    );
    await tester.pumpWidget(_harness(cubit));
    expect(find.text('Position.X'), findsOneWidget);

    // Unpin reveals on hover; move the pointer over the row first.
    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: Offset.zero);
    addTearDown(gesture.removePointer);
    await gesture.moveTo(tester.getCenter(find.text('Position.X')));
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.push_pin));
    await tester.pumpAndSettle();

    expect(find.byType(ReorderableListView), findsNothing);
    expect(cubit.state.pinnedKeys, isEmpty);
    await cubit.close();
  });

  testWidgets('drag proxy keeps the editor font over a sans overlay', (
    tester,
  ) async {
    // Reproduce what the drag Overlay imposes: an ambient DefaultTextStyle
    // with a non-editor (sans) family, the condition under which a label
    // that inherits its family flips to sans mid-drag.
    final theme = defaultTestWorkbenchTheme;
    await tester.pumpWidget(
      MaterialApp(
        home: DefaultTextStyle(
          style: const TextStyle(fontFamily: 'OverlaySans'),
          child: Builder(
            builder: (context) =>
                pinnedDragProxy(const Text('axis.x.pos-cmd'), theme),
          ),
        ),
      ),
    );

    final span =
        tester.renderObject<RenderParagraph>(find.text('axis.x.pos-cmd')).text
            as TextSpan;
    // The proxy re-applies the editor family despite the sans ancestor.
    expect(span.style?.fontFamily, theme.editorStyle.fontFamily);
    expect(span.style?.fontFamily, isNot('OverlaySans'));
  });

  testWidgets('row shows a full-width hover highlight on hover', (
    tester,
  ) async {
    final cubit = await _cubit(
      tester,
      const AppPreferences().copyWith(
        pinnedItemKeys: {
          'Shapeoko': ['Realtime Status/Position/X'],
        },
      ),
    );
    await tester.pumpWidget(_harness(cubit));

    final hoverColor = defaultTestWorkbenchTheme.listHoverBackground;
    bool highlighted() => tester
        .widgetList<ColoredBox>(find.byType(ColoredBox))
        .any((b) => b.color == hoverColor);

    // No highlight at rest.
    expect(highlighted(), isFalse);

    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: Offset.zero);
    addTearDown(gesture.removePointer);
    await gesture.moveTo(tester.getCenter(find.text('Position.X')));
    await tester.pumpAndSettle();

    expect(highlighted(), isTrue);
    await cubit.close();
  });

  testWidgets('reserves the shared key-column width', (tester) async {
    final cubit = await _cubit(
      tester,
      const AppPreferences().copyWith(
        pinnedItemKeys: {
          'Shapeoko': ['Realtime Status/Position/X'],
        },
      ),
    );
    await tester.pumpWidget(_harness(cubit));

    // The label sits in a fixed-width box (the passed keyColumnWidth) so its
    // value aligns with the tree values below.
    final keyBox = tester
        .widgetList<SizedBox>(find.byType(SizedBox))
        .where((b) => b.width == 120);
    expect(keyBox, isNotEmpty);
    await cubit.close();
  });

  testWidgets('a pinned pin row carries its type/direction annotation', (
    tester,
  ) async {
    final cubit = await _cubit(
      tester,
      const AppPreferences().copyWith(
        pinnedItemKeys: {
          'Shapeoko': ['Pins & Signals/joint/0/pos-fb'],
        },
      ),
    );
    await tester.pumpWidget(_harness(cubit));
    expect(find.text('joint.0.pos-fb'), findsOneWidget);
    expect(find.text('1.000'), findsOneWidget);
    // The decoded direction and type render as two columns after the value,
    // direction first, dimmed to half opacity off-hover.
    final base = defaultTestWorkbenchTheme.descriptionForeground;
    final dimmed = base.withValues(alpha: base.a * 0.5);
    final direction = tester.widget<Text>(find.text('in'));
    final type = tester.widget<Text>(find.text('float'));
    expect(direction.style?.color, dimmed);
    expect(type.style?.color, dimmed);

    // Hovering the row lifts the annotation to full opacity.
    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: Offset.zero);
    addTearDown(gesture.removePointer);
    await gesture.moveTo(tester.getCenter(find.text('joint.0.pos-fb')));
    await tester.pump();
    expect(tester.widget<Text>(find.text('in')).style?.color, base);
    expect(tester.widget<Text>(find.text('float')).style?.color, base);
    await cubit.close();
  });

  testWidgets('a pinned curated row shows no annotation', (tester) async {
    final cubit = await _cubit(
      tester,
      const AppPreferences().copyWith(
        pinnedItemKeys: {
          'Shapeoko': ['Realtime Status/Position/X'],
        },
      ),
    );
    await tester.pumpWidget(_harness(cubit));
    expect(find.text('Position.X'), findsOneWidget);
    expect(find.text('float'), findsNothing);
    await cubit.close();
  });

  testWidgets('absent pin renders identity-only with a dash value', (
    tester,
  ) async {
    final cubit = await _cubit(
      tester,
      const AppPreferences().copyWith(
        pinnedItemKeys: {
          'Shapeoko': ['Pins & Signals/missing.signal'],
        },
      ),
    );
    await tester.pumpWidget(_harness(cubit));
    expect(find.text('missing.signal'), findsOneWidget);
    expect(find.text('—'), findsOneWidget);
    await cubit.close();
  });

  testWidgets('a pinned HAL row shows the display-rate sample, not the '
      'slow-tree value', (tester) async {
    // Full-rate value sampling (§spec:live-introspection): the bridge's
    // by-name sample overrides the slow bulk-walk value for a HAL-backed
    // pinned row, keyed by the row's HAL node name.
    final cubit = await _cubit(
      tester,
      const AppPreferences().copyWith(
        pinnedItemKeys: {
          'Shapeoko': ['Pins & Signals/joint/0/pos-fb'],
        },
      ),
    );
    final controller = StreamController<Map<String, String>>.broadcast();
    final samples = PinnedSamplesCubit(
      _FakeDistributor(controller.stream),
      FakeConnectionStateProvider.opened(),
    );
    await tester.pumpWidget(_harness(cubit, samples: samples));

    // Before any sample, the slow-tree value shows.
    expect(find.text('1.000'), findsOneWidget);

    // A display-rate sample for the pin's HAL name overrides it.
    controller.add({'joint.0.pos-fb': '42.750'});
    await tester.pump();

    expect(find.text('42.750'), findsOneWidget);
    expect(find.text('1.000'), findsNothing);

    await cubit.close();
    await samples.close();
    await controller.close();
  });

  testWidgets('a raw float sample is formatted to the curated decimals', (
    tester,
  ) async {
    // The bridge samples a HAL float as raw str(float); the region rounds it
    // to the curated coordinate precision so the pinned value matches the
    // tree (§spec:live-introspection).
    final cubit = await _cubit(
      tester,
      const AppPreferences().copyWith(
        pinnedItemKeys: {
          'Shapeoko': ['Pins & Signals/joint/0/pos-fb'],
        },
      ),
    );
    final controller = StreamController<Map<String, String>>.broadcast();
    final samples = PinnedSamplesCubit(
      _FakeDistributor(controller.stream),
      FakeConnectionStateProvider.opened(),
    );
    await tester.pumpWidget(_harness(cubit, samples: samples));

    controller.add({'joint.0.pos-fb': '-786.7749998274526'});
    await tester.pump();

    expect(find.text('-786.775'), findsOneWidget);
    expect(find.text('-786.7749998274526'), findsNothing);

    await cubit.close();
    await samples.close();
    await controller.close();
  });

  testWidgets('a sample for a curated (non-HAL) pin is ignored', (
    tester,
  ) async {
    // A curated row carries no kind, so it is never overlaid even if a
    // same-named sample arrives.
    final cubit = await _cubit(
      tester,
      const AppPreferences().copyWith(
        pinnedItemKeys: {
          'Shapeoko': ['Realtime Status/Position/X'],
        },
      ),
    );
    final controller = StreamController<Map<String, String>>.broadcast();
    final samples = PinnedSamplesCubit(
      _FakeDistributor(controller.stream),
      FakeConnectionStateProvider.opened(),
    );
    await tester.pumpWidget(_harness(cubit, samples: samples));

    controller.add({'Position.X': '99.999'});
    await tester.pump();

    expect(find.text('10.000'), findsOneWidget);
    expect(find.text('99.999'), findsNothing);

    await cubit.close();
    await samples.close();
    await controller.close();
  });
}
