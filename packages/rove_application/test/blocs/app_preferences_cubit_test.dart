import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

class MockAppPreferencesRepository extends Mock
    implements AppPreferencesRepository {}

void main() {
  late MockAppPreferencesRepository repo;

  setUpAll(() {
    registerFallbackValue(const AppPreferences());
  });

  setUp(() {
    repo = MockAppPreferencesRepository();
    when(() => repo.load()).thenAnswer((_) async => const AppPreferences());
    when(() => repo.save(any())).thenAnswer((_) async {});
  });

  test('loaded completes after the initial load', () async {
    when(() => repo.load()).thenAnswer(
      (_) async => const AppPreferences().copyWith(sidebarWidth: 280),
    );
    final cubit = AppPreferencesCubit(repo);
    await cubit.loaded;
    expect(cubit.state.sidebarWidth, 280);
  });

  test('setSidebarWidth emits and persists the new width', () async {
    final cubit = AppPreferencesCubit(repo);
    await cubit.loaded;

    await cubit.setSidebarWidth(320);

    expect(cubit.state.sidebarWidth, 320);
    verify(
      () => repo.save(
        any(that: predicate<AppPreferences>((p) => p.sidebarWidth == 320)),
      ),
    ).called(1);
  });

  test('setPanelHeight emits and persists the new height', () async {
    final cubit = AppPreferencesCubit(repo);
    await cubit.loaded;

    await cubit.setPanelHeight(240);

    expect(cubit.state.panelHeight, 240);
    verify(
      () => repo.save(
        any(that: predicate<AppPreferences>((p) => p.panelHeight == 240)),
      ),
    ).called(1);
  });

  test('layout-customization setters emit and persist', () async {
    final cubit = AppPreferencesCubit(repo);
    await cubit.loaded;

    await cubit.setSidebarOnRight(true);
    await cubit.setPrimarySidebarVisible(false);
    await cubit.setSecondarySidebarVisible(true);
    await cubit.setStatusBarVisible(false);
    await cubit.setZenMode(true);
    await cubit.setCenteredLayout(true);
    await cubit.setSecondarySidebarWidth(280);

    expect(cubit.state.sidebarOnRight, isTrue);
    expect(cubit.state.primarySidebarVisible, isFalse);
    expect(cubit.state.secondarySidebarVisible, isTrue);
    expect(cubit.state.statusBarVisible, isFalse);
    expect(cubit.state.zenMode, isTrue);
    expect(cubit.state.centeredLayout, isTrue);
    expect(cubit.state.secondarySidebarWidth, 280);
    verify(() => repo.save(any())).called(7);
  });

  test('setActiveSectionId emits and persists the section', () async {
    final cubit = AppPreferencesCubit(repo);
    await cubit.loaded;

    await cubit.setActiveSectionId('runJob');

    expect(cubit.state.activeSectionId, 'runJob');
    verify(
      () => repo.save(
        any(
          that: predicate<AppPreferences>((p) => p.activeSectionId == 'runJob'),
        ),
      ),
    ).called(1);
  });

  test('setViewPaneSizes merges over existing per-container sizing', () async {
    final cubit = AppPreferencesCubit(repo);
    await cubit.loaded;

    await cubit.setViewPaneSizes('workpieceSetup', {'probe': 200});
    await cubit.setViewPaneSizes('runJob', {'run': 150});

    expect(cubit.state.viewPaneSizes['workpieceSetup'], {'probe': 200});
    expect(cubit.state.viewPaneSizes['runJob'], {'run': 150});
    verify(() => repo.save(any())).called(2);
  });

  test('setPanelAlignment emits and persists the alignment', () async {
    final cubit = AppPreferencesCubit(repo);
    await cubit.loaded;

    await cubit.setPanelAlignment('right');

    expect(cubit.state.panelAlignment, 'right');
    verify(
      () => repo.save(
        any(
          that: predicate<AppPreferences>((p) => p.panelAlignment == 'right'),
        ),
      ),
    ).called(1);
  });

  test('setViewPaneOrder persists the container order', () async {
    final cubit = AppPreferencesCubit(repo);
    await cubit.loaded;

    await cubit.setViewPaneOrder('workpieceSetup', ['probe', 'manual']);

    expect(cubit.state.viewPaneOrder['workpieceSetup'], ['probe', 'manual']);
    verify(() => repo.save(any())).called(1);
  });

  test(
    'setViewExpanded/setViewVisible merge per view without clobbering',
    () async {
      final cubit = AppPreferencesCubit(repo);
      await cubit.loaded;

      await cubit.setViewExpanded('workpieceSetup', 'probe', false);
      await cubit.setViewExpanded('workpieceSetup', 'manual', true);
      await cubit.setViewVisible('workpieceSetup', 'probe', false);

      expect(cubit.state.viewPaneExpanded['workpieceSetup'], {
        'probe': false,
        'manual': true,
      });
      expect(cubit.state.viewPaneVisible['workpieceSetup'], {'probe': false});
      verify(() => repo.save(any())).called(3);
    },
  );
}
