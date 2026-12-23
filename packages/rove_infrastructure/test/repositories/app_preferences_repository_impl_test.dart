import 'package:flutter_test/flutter_test.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_infrastructure/src/repositories/app_preferences_repository_impl.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late SharedPreferencesAppPreferencesRepository repo;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    repo = SharedPreferencesAppPreferencesRepository();
  });

  test('load returns defaults with an empty pinned-key map', () async {
    final prefs = await repo.load();
    expect(prefs.pinnedItemKeys, isEmpty);
  });

  test('round-trips the per-profile pinned-key map', () async {
    final saved = const AppPreferences().copyWith(
      pinnedItemKeys: {
        'Shapeoko': ['Realtime Status/Position/X', 'Safety/E-Stop'],
        'LinuxCNC Sim': ['Pins & Signals/joint.0.pos-fb'],
      },
    );
    await repo.save(saved);

    final loaded = await repo.load();
    expect(loaded.pinnedItemKeys['Shapeoko'], [
      'Realtime Status/Position/X',
      'Safety/E-Stop',
    ]);
    expect(loaded.pinnedItemKeys['LinuxCNC Sim'], [
      'Pins & Signals/joint.0.pos-fb',
    ]);
  });

  test('preserves pin order through a round-trip', () async {
    final saved = const AppPreferences().copyWith(
      pinnedItemKeys: {
        'Shapeoko': ['c', 'a', 'b'],
      },
    );
    await repo.save(saved);

    final loaded = await repo.load();
    expect(loaded.pinnedItemKeys['Shapeoko'], ['c', 'a', 'b']);
  });

  test('load returns null layout geometry when none persisted', () async {
    final prefs = await repo.load();
    expect(prefs.sidebarWidth, isNull);
    expect(prefs.panelHeight, isNull);
  });

  test('round-trips sidebar width and panel height', () async {
    final saved = const AppPreferences().copyWith(
      sidebarWidth: 320,
      panelHeight: 240,
    );
    await repo.save(saved);

    final loaded = await repo.load();
    expect(loaded.sidebarWidth, 320);
    expect(loaded.panelHeight, 240);
  });

  test(
    'load returns shell-default layout customization when none persisted',
    () async {
      final prefs = await repo.load();
      expect(prefs.sidebarOnRight, isFalse);
      expect(prefs.primarySidebarVisible, isTrue);
      // Secondary defaults visible: it hosts Manual Control (§spec:ui-layout).
      expect(prefs.secondarySidebarVisible, isTrue);
      expect(prefs.statusBarVisible, isTrue);
      expect(prefs.zenMode, isFalse);
      expect(prefs.centeredLayout, isFalse);
      expect(prefs.secondarySidebarWidth, isNull);
    },
  );

  test('round-trips layout customization flags', () async {
    final saved = const AppPreferences().copyWith(
      sidebarOnRight: true,
      primarySidebarVisible: false,
      secondarySidebarVisible: true,
      statusBarVisible: false,
      zenMode: true,
      centeredLayout: true,
      secondarySidebarWidth: 280,
    );
    await repo.save(saved);

    final loaded = await repo.load();
    expect(loaded.sidebarOnRight, isTrue);
    expect(loaded.primarySidebarVisible, isFalse);
    expect(loaded.secondarySidebarVisible, isTrue);
    expect(loaded.statusBarVisible, isFalse);
    expect(loaded.zenMode, isTrue);
    expect(loaded.centeredLayout, isTrue);
    expect(loaded.secondarySidebarWidth, 280);
  });

  test(
    'load returns defaults for view/alignment state when none persisted',
    () async {
      final prefs = await repo.load();
      expect(prefs.activeSectionId, isNull);
      expect(prefs.viewPaneSizes, isEmpty);
      expect(prefs.panelAlignment, 'center');
    },
  );

  test('round-trips active section, pane sizes, and panel alignment', () async {
    final saved = const AppPreferences().copyWith(
      activeSectionId: 'runJob',
      viewPaneSizes: {
        'workpieceSetup': {'manual-control': 120, 'probe': 200},
      },
      panelAlignment: 'right',
    );
    await repo.save(saved);

    final loaded = await repo.load();
    expect(loaded.activeSectionId, 'runJob');
    expect(loaded.viewPaneSizes['workpieceSetup'], {
      'manual-control': 120.0,
      'probe': 200.0,
    });
    expect(loaded.panelAlignment, 'right');
  });

  test('load returns empty view-stack maps when none persisted', () async {
    final prefs = await repo.load();
    expect(prefs.viewPaneOrder, isEmpty);
    expect(prefs.viewPaneExpanded, isEmpty);
    expect(prefs.viewPaneVisible, isEmpty);
  });

  test('round-trips view-stack order, expansion, and visibility', () async {
    final saved = const AppPreferences().copyWith(
      viewPaneOrder: {
        'workpieceSetup': ['probe', 'manual-control', 'work-coordinates'],
      },
      viewPaneExpanded: {
        'workpieceSetup': {'probe': false, 'manual-control': true},
      },
      viewPaneVisible: {
        'workpieceSetup': {'work-coordinates': false},
      },
    );
    await repo.save(saved);

    final loaded = await repo.load();
    expect(loaded.viewPaneOrder['workpieceSetup'], [
      'probe',
      'manual-control',
      'work-coordinates',
    ]);
    expect(loaded.viewPaneExpanded['workpieceSetup'], {
      'probe': false,
      'manual-control': true,
    });
    expect(loaded.viewPaneVisible['workpieceSetup'], {
      'work-coordinates': false,
    });
  });

  test('save preserves other preference fields', () async {
    final saved = const AppPreferences().copyWith(
      colorThemeName: 'light_modern.json',
      pinnedItemKeys: {
        'Shapeoko': ['Realtime Status/Position/X'],
      },
    );
    await repo.save(saved);

    final loaded = await repo.load();
    expect(loaded.colorThemeName, 'light_modern.json');
    expect(loaded.pinnedItemKeys['Shapeoko'], ['Realtime Status/Position/X']);
  });
}
