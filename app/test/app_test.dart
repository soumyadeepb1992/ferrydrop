import 'package:ferrydrop/src/app.dart';
import 'package:ferrydrop/src/settings/theme_mode_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

const _phone = Size(360, 740);
const _laptop = Size(1280, 800);

Future<void> _pumpApp(WidgetTester tester, Size size) async {
  tester.view
    ..physicalSize = size
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final preferences = await SharedPreferencesWithCache.create(
    cacheOptions: const SharedPreferencesWithCacheOptions(),
  );
  await tester.pumpWidget(
    ProviderScope(
      key: UniqueKey(),
      overrides: [preferencesProvider.overrideWithValue(preferences)],
      child: const FerryDropApp(),
    ),
  );
}

ThemeMode? _themeMode(WidgetTester tester) =>
    tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode;

void main() {
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  testWidgets('opens each screen from the bottom bar on a phone', (
    tester,
  ) async {
    await _pumpApp(tester, _phone);
    expect(find.byType(NavigationRail), findsNothing);

    for (final (label, content) in [
      ('Receive', 'Receiving is not ready yet'),
      ('History', 'No transfers yet'),
      ('Settings', 'Theme'),
      ('Send', 'Sending is not ready yet'),
    ]) {
      await tester.tap(
        find.descendant(
          of: find.byType(NavigationBar),
          matching: find.text(label),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(content), findsOneWidget);
    }
  });

  testWidgets('uses a side rail in a wide window', (tester) async {
    await _pumpApp(tester, _laptop);
    expect(find.byType(NavigationRail), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
  });

  testWidgets('remembers the chosen theme after a restart', (tester) async {
    await _pumpApp(tester, _phone);
    expect(_themeMode(tester), ThemeMode.system);

    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dark'));
    await tester.pumpAndSettle();
    expect(_themeMode(tester), ThemeMode.dark);

    await _pumpApp(tester, _phone);
    expect(_themeMode(tester), ThemeMode.dark);
  });

  testWidgets('fits a small phone with very large text', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await _pumpApp(tester, const Size(320, 480));
    await tester.tap(find.byIcon(Icons.settings_outlined));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('meets accessibility guidelines', (tester) async {
    final semantics = tester.ensureSemantics();
    await _pumpApp(tester, _phone);
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    await expectLater(tester, meetsGuideline(textContrastGuideline));
    semantics.dispose();
  });
}
