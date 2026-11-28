import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:godothub/design/design.dart';
import 'package:godothub/ui/core/interaction.dart';

GhTheme _theme({String accent = '#457ff2', String background = '#15171c', String mode = 'dark'}) => GhTheme.fromSettings(
  accentColor: accent,
  backgroundColor: background,
  themeMode: mode,
  themePreset: 'custom',
  raisedContrast: 8,
  cornerRadius: defaultCornerRadius,
  uiDensity: defaultUiDensity,
  fontScale: defaultFontScale,
  projectIconOpacity: defaultProjectIconOpacity,
  showScrollbars: true,
  platformBrightness: Brightness.dark,
);

void main() {
  test('white stays on the default accent and light accents get dark text', () {
    expect(_theme().onAccent, const Color(0xFFFFFFFF));
    final yellow = _theme(accent: '#facc15');
    expect(ghContrast(yellow.onAccent, yellow.accent), greaterThanOrEqualTo(3));
    expect(yellow.onAccent, isNot(const Color(0xFFFFFFFF)));
  });

  test('the hover fill keeps the label readable', () {
    for (final accent in ['#457ff2', '#2dd4bf', '#facc15', '#22c55e', '#ef4444']) {
      final theme = _theme(accent: accent);
      expect(ghContrast(theme.onAccent, theme.accentHover), greaterThanOrEqualTo(3), reason: accent);
    }
  });

  test('status colours reach 4.5:1 as text on a light base', () {
    final light = _theme(background: '#f8f9fa', mode: 'light');
    for (final colour in [light.amberText, light.mintText, light.dangerText]) {
      expect(ghContrast(colour, light.base), greaterThanOrEqualTo(4.5));
    }
  });

  test('muted text is raised only as far as it needs to be', () {
    final dark = _theme();
    final soft = dark.mutedText(0.4);
    expect(soft.a, greaterThan(0.4));
    expect(soft.a, lessThanOrEqualTo(1));
    expect(ghContrast(Color.alphaBlend(soft, dark.base), dark.base), greaterThanOrEqualTo(2.9));
    // Tiers stay apart and in order: a stronger request is never weaker than a softer one.
    expect(dark.mutedText(0.7).a, greaterThan(soft.a));
    expect(dark.mutedText(0.6).a, greaterThan(dark.mutedText(0.5).a));
    expect(dark.mutedText(1), dark.muted);
  });

  testWidgets('a keyboard-focused control paints a focus ring and keeps its size', (tester) async {
    final theme = _theme();
    Future<Size> pump(bool visible) async {
      await tester.pumpWidget(
        Theme(
          data: theme.toThemeData(),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Center(
              child: GhFocusRing(
                visible: visible,
                borderRadius: BorderRadius.circular(8),
                child: const SizedBox(width: 80, height: 30),
              ),
            ),
          ),
        ),
      );
      return tester.getSize(find.byType(GhFocusRing));
    }

    GhInputModality.keyboard.value = true;
    addTearDown(() => GhInputModality.keyboard.value = false);
    final hidden = await pump(false);
    final shown = await pump(true);
    expect(shown, hidden);
    final paint = tester.widget<CustomPaint>(find.descendant(of: find.byType(GhFocusRing), matching: find.byType(CustomPaint)).first);
    expect(paint.foregroundPainter, isNotNull);
  });

  testWidgets('no ring is painted when the last input was not the keyboard', (tester) async {
    GhInputModality.keyboard.value = false;
    await tester.pumpWidget(
      Theme(
        data: _theme().toThemeData(),
        child: const Directionality(
          textDirection: TextDirection.ltr,
          child: Center(child: GhFocusRing(visible: true, child: SizedBox(width: 80, height: 30))),
        ),
      ),
    );
    final paint = tester.widget<CustomPaint>(find.descendant(of: find.byType(GhFocusRing), matching: find.byType(CustomPaint)).first);
    expect(paint.foregroundPainter, isNull);
  });
}

