import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:godothub/design/design.dart';
import 'package:godothub/i18n/i18n.dart';
import 'package:godothub/projects/git_branch_chip.dart';
import 'package:godothub/src/rust/api/types.dart';
import 'package:godothub/ui/core/interaction.dart';

import '../ui/i18n_setup.dart';

GitStatus status({bool dirty = false, int? ahead, int? behind, String branch = 'main'}) =>
    GitStatus(branch: branch, hasUncommitted: dirty, isRepo: true, ahead: ahead, behind: behind);

Widget host(GhTheme theme, Widget child) => MaterialApp(
  theme: theme.toThemeData(),
  home: Scaffold(body: Center(child: child)),
);

GhAnimatedBox box(WidgetTester tester) =>
    tester.widget<GhAnimatedBox>(find.descendant(of: find.byType(GitBranchChip), matching: find.byType(GhAnimatedBox)));

Color? textColor(WidgetTester tester, String text) => tester.widget<Text>(find.text(text)).style?.color;

Color? borderColor(GhAnimatedBox box) => (box.border as Border?)?.top.color;

void main() {
  setUp(setUpTestI18n);

  final dark = GhTheme.defaults();
  final light = GhTheme.fromPalette(themePreset('github-light')!);

  for (final style in GitBranchChipStyle.values) {
    group('GitBranchChip ${style.name}', () {
      testWidgets('clean shows the branch alone in muted text', (tester) async {
        await tester.pumpWidget(host(dark, GitBranchChip(status: status(ahead: 0, behind: 0), style: style, onPressed: () {})));
        expect(find.text('main'), findsOneWidget);
        expect(find.textContaining('↑'), findsNothing);
        expect(find.textContaining('↓'), findsNothing);
        expect(textColor(tester, 'main'), dark.muted);
        expect(borderColor(box(tester))?.a, 0);
      });

      testWidgets('uncommitted is amber', (tester) async {
        await tester.pumpWidget(host(dark, GitBranchChip(status: status(dirty: true), style: style, onPressed: () {})));
        expect(textColor(tester, 'main'), dark.amberText);
        expect(box(tester).color, dark.amber.withValues(alpha: 0.1));
        expect(borderColor(box(tester)), dark.amber.withValues(alpha: 0.25));
      });

      testWidgets('ahead is accent and shows the push count', (tester) async {
        await tester.pumpWidget(host(dark, GitBranchChip(status: status(ahead: 2, behind: 0), style: style, onPressed: () {})));
        expect(find.text('main'), findsOneWidget);
        expect(find.text('↑2'), findsOneWidget);
        final fill = dark.accent.withValues(alpha: 0.1);
        final text = ghReadable(dark.accentBright, Color.alphaBlend(fill, dark.base), toward: dark.ink);
        expect(textColor(tester, 'main'), text);
        expect(textColor(tester, '↑2'), text);
        expect(box(tester).color, fill);
        expect(borderColor(box(tester)), dark.accent.withValues(alpha: 0.25));
      });

      testWidgets('behind is mint and shows the pull count', (tester) async {
        await tester.pumpWidget(host(dark, GitBranchChip(status: status(ahead: 0, behind: 1), style: style, onPressed: () {})));
        expect(find.text('↓1'), findsOneWidget);
        expect(textColor(tester, 'main'), dark.mintText);
        expect(textColor(tester, '↓1'), dark.mintText);
        expect(box(tester).color, dark.mint.withValues(alpha: 0.1));
        expect(borderColor(box(tester)), dark.mint.withValues(alpha: 0.25));
      });

      testWidgets('diverged is danger and shows both counts', (tester) async {
        await tester.pumpWidget(host(dark, GitBranchChip(status: status(ahead: 2, behind: 1), style: style, onPressed: () {})));
        expect(find.text('↑2 ↓1'), findsOneWidget);
        expect(textColor(tester, 'main'), dark.dangerText);
        expect(box(tester).color, dark.danger.withValues(alpha: 0.1));
        expect(borderColor(box(tester)), dark.danger.withValues(alpha: 0.25));
      });

      testWidgets('uncommitted keeps amber but still shows the counts', (tester) async {
        await tester.pumpWidget(
          host(dark, GitBranchChip(status: status(dirty: true, ahead: 2, behind: 1), style: style, onPressed: () {})),
        );
        expect(find.text('↑2 ↓1'), findsOneWidget);
        expect(textColor(tester, '↑2 ↓1'), dark.amberText);
        expect(box(tester).color, dark.amber.withValues(alpha: 0.1));
      });

      testWidgets('light theme uses the readable text colours', (tester) async {
        await tester.pumpWidget(host(light, GitBranchChip(status: status(ahead: 0, behind: 1), style: style, onPressed: () {})));
        expect(textColor(tester, 'main'), light.mintText);
        expect(ghContrast(light.mintText, light.base), greaterThanOrEqualTo(4.5));
        await tester.pumpWidget(host(light, GitBranchChip(status: status(ahead: 3, behind: 0), style: style, onPressed: () {})));
        final fill = light.accent.withValues(alpha: 0.1);
        expect(ghContrast(textColor(tester, 'main')!, Color.alphaBlend(fill, light.base)), greaterThanOrEqualTo(4.5));
      });

      testWidgets('a long branch name never hides the counts', (tester) async {
        final name = 'feature/${'very-long-branch-name-' * 6}';
        await tester.pumpWidget(
          host(
            dark,
            SizedBox(
              width: 160,
              child: GitBranchChip(
                status: status(branch: name, ahead: 2, behind: 1),
                style: style,
                onPressed: () {},
              ),
            ),
          ),
        );
        expect(tester.takeException(), isNull);
        expect(find.text('↑2 ↓1'), findsOneWidget);
        final chip = tester.getRect(find.byType(GitBranchChip));
        expect(chip.contains(tester.getRect(find.text('↑2 ↓1')).center), isTrue);
      });

      testWidgets('is clickable and the tooltip names the counts', (tester) async {
        var taps = 0;
        await tester.pumpWidget(host(dark, GitBranchChip(status: status(ahead: 2, behind: 1), style: style, onPressed: () => taps++)));
        await tester.tap(find.byType(GitBranchChip));
        expect(taps, 1);
        final pressable = tester.widget<GhPressable>(find.descendant(of: find.byType(GitBranchChip), matching: find.byType(GhPressable)));
        expect(pressable.tooltip, contains(ghTr('git:commits_to_push', count: 2)));
        expect(pressable.tooltip, contains(ghTr('git:commits_to_pull', count: 1)));
        expect(pressable.tooltip, contains('2 commit(s) to push'));
        expect(pressable.tooltip, contains('1 commit(s) to pull'));
      });
    });
  }
}
