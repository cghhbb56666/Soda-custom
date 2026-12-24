import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:soda/main.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('12 built-in themes, each with light and dark palettes', () {
    expect(sodaThemes.length, 12);
    expect(sodaThemes.map((t) => t.id).toSet().length, 12);
    expect(sodaThemes.map((t) => t.name).toSet().length, 12);
    for (final theme in sodaThemes) {
      expect(theme.light.dark, isFalse, reason: theme.id);
      expect(theme.dark.dark, isTrue, reason: theme.id);
      expect(theme.light.id, theme.id);
      expect(theme.dark.id, theme.id);
    }
    expect(sodaThemes.first.name, '奶油汽水');
    expect(sodaThemes.first.light.accent, const Color(0xFFD94B43));
    expect(sodaThemes.first.light.background, const Color(0xFFF6F5F1));
    expect(sodaThemeById('sea-salt').accent, const Color(0xFF0E7FA8));
    expect(sodaThemeById('sea-salt', dark: true).dark, isTrue);
    expect(sodaThemeById('graphite-gold', dark: true).accent,
        const Color(0xFFD9A62E));
    expect(sodaThemeById('graphite-gold').dark, isFalse);
    // Unknown ids fall back to the default theme, never crash.
    expect(sodaThemeById('nope').id, 'cream');
    expect(sodaThemeById(null).id, 'cream');
  });

  test('custom spec derives brightness, card and mini from picked colours', () {
    final light =
        sodaCustomSpec(const Color(0xFF0E7FA8), const Color(0xFFECF4F7));
    expect(light.dark, isFalse);
    expect(light.accent, const Color(0xFF0E7FA8));
    expect(light.background, const Color(0xFFECF4F7));

    final dark =
        sodaCustomSpec(const Color(0xFFD9A62E), const Color(0xFF101113));
    expect(dark.dark, isTrue);
    expect(dark.card.computeLuminance(),
        greaterThan(dark.background.computeLuminance()));
  });

  test('palette derives light/deep/muted/gradient from the accent', () {
    final palette = SodaPalette(sodaThemeById('mint'));
    expect(palette.accent, const Color(0xFF12A150));
    expect(palette.accentLight.computeLuminance(),
        greaterThan(palette.accent.computeLuminance()));
    expect(palette.accentDeep.computeLuminance(),
        lessThan(palette.accent.computeLuminance()));
    expect(palette.accentGradient.colors.length, 3);
    expect(palette.accentSoft, palette.mini);
  });

  test('old save migrates: dark becomes 午夜黑胶, other settings kept', () async {
    SharedPreferences.setMockInitialValues({
      'soda.library.v1': jsonEncode({
        'theme': 'dark',
        'ambient': 0.9,
        'quality': 'lossless',
        'history': ['晴天'],
      }),
    });
    final store = Store();
    await store.load();
    expect(store.themeId, 'vinyl');
    expect(store.themeSpec.dark, isTrue);
    expect(store.searchHistory, ['晴天']);

    await store.save();
    final prefs = await SharedPreferences.getInstance();
    final saved =
        jsonDecode(prefs.getString('soda.library.v1')!) as Map<String, dynamic>;
    expect(saved['themeId'], 'vinyl');
    // Unknown fields from other builds ride through untouched.
    expect(saved['ambient'], 0.9);
    expect(saved['history'], ['晴天']);
  });

  test('old light save keeps 奶油汽水, fresh install follows system', () async {
    SharedPreferences.setMockInitialValues({
      'soda.library.v1': jsonEncode({'theme': 'light'}),
    });
    final store = Store();
    await store.load();
    expect(store.themeId, 'cream');

    SharedPreferences.setMockInitialValues({});
    final fresh = Store();
    await fresh.load();
    // A fresh install follows the system on the cream theme:
    // its light palette by day, its dark palette at night.
    expect(fresh.themeId, 'cream');
    expect(fresh.appearance, sodaSystemThemeId);
    expect(fresh.themeSpec.id, 'cream');
    expect(fresh.themeSpec.dark, isFalse);
    fresh.setSystemBrightness(Brightness.dark);
    expect(fresh.themeSpec.id, 'cream');
    expect(fresh.themeSpec.dark, isTrue);
  });

  test('every theme follows system and fixed appearance modes', () async {
    SharedPreferences.setMockInitialValues({});
    final store = Store();
    for (final theme in sodaThemes) {
      store.setTheme(theme.id);
      store.setAppearance(sodaSystemThemeId);
      store.setSystemBrightness(Brightness.dark);
      expect(store.themeSpec.dark, isTrue, reason: theme.id);
      expect(store.themeSpec.id, theme.id);
      store.setSystemBrightness(Brightness.light);
      expect(store.themeSpec.dark, isFalse, reason: theme.id);
      store.setAppearance('dark');
      expect(store.themeSpec.dark, isTrue, reason: theme.id);
      store.setAppearance('light');
      expect(store.themeSpec.dark, isFalse, reason: theme.id);
    }
    await Future<void>.delayed(Duration.zero);
    final back = Store();
    await back.load();
    expect(back.appearance, 'light');
  });

  test('legacy picked theme keeps its scheme after upgrade', () async {
    SharedPreferences.setMockInitialValues({
      'soda.library.v1': jsonEncode({'themeId': 'sakura'}),
    });
    final store = Store();
    await store.load();
    store.setSystemBrightness(Brightness.dark);
    expect(store.appearance, 'light');
    expect(store.themeSpec.dark, isFalse);

    SharedPreferences.setMockInitialValues({
      'soda.library.v1': jsonEncode({'themeId': 'deep-sea'}),
    });
    final dark = Store();
    await dark.load();
    expect(dark.appearance, 'dark');
    expect(dark.themeSpec.dark, isTrue);
  });

  test('custom colours persist and reload', () async {
    SharedPreferences.setMockInitialValues({});
    final store = Store();
    store.setCustomColors(const Color(0xFF7B61C9), const Color(0xFF101113));
    expect(store.themeId, sodaCustomThemeId);
    expect(store.themeSpec.accent, const Color(0xFF7B61C9));
    expect(store.themeSpec.dark, isTrue);
    // save() is fire-and-forget from setCustomColors; wait a tick.
    await Future<void>.delayed(Duration.zero);

    final back = Store();
    await back.load();
    expect(back.themeId, sodaCustomThemeId);
    expect(back.customAccent, const Color(0xFF7B61C9));
    expect(back.customBackground, const Color(0xFF101113));
  });

  testWidgets('theme grid tap switches the store theme', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = Store();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(child: SodaThemeGrid(store: store)),
      ),
    ));
    expect(find.text('跟随系统'), findsOneWidget);
    expect(find.text('奶油汽水'), findsWidgets);
    expect(find.text('石墨金'), findsOneWidget);
    expect(find.text('自定义'), findsOneWidget);

    await tester.tap(find.text('海盐蓝'));
    await tester.pump();
    expect(store.themeId, 'sea-salt');
    expect(store.themeSpec.accent, const Color(0xFF0E7FA8));
  });

  testWidgets('custom page swatch applies live', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = Store();
    await tester.pumpWidget(MaterialApp(
      home: CustomThemePage(store: store),
    ));
    // No top bar title anywhere: only the back icon.
    expect(find.text('自定义主题'), findsNothing);
    expect(find.text('强调色'), findsOneWidget);
    expect(find.text('背景色'), findsOneWidget);

    // Tap the second swatch (a coral that is not the current accent).
    final swatch = find.byWidgetPredicate((w) =>
        w is Container &&
        w.decoration is BoxDecoration &&
        (w.decoration! as BoxDecoration).color == const Color(0xFFF06A60) &&
        (w.decoration! as BoxDecoration).shape == BoxShape.circle);
    await tester.ensureVisible(swatch);
    await tester.tap(swatch);
    await tester.pump();
    expect(store.themeId, sodaCustomThemeId);
    expect(store.customAccent, isNot(sodaRed));
  });
}
