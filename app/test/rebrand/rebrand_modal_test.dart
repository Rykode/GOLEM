import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show ValueKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:godothub/modals/rebrand_modal.dart';
import 'package:godothub/rebrand/rebrand.dart';
import 'package:godothub/src/ui_prefs.dart';
import 'package:godothub/ui/feedback/modal_events.dart';

import '../projects/project_actions_test.dart' as base;
import '../support/fake_rust.dart';
import '../ui/i18n_setup.dart';

void main() {
  setUpAll(() async {
    await base.loadFont('Inter', ['assets/fonts/inter-latin.ttf']);
  });
  setUp(setUpTestI18n);
  setUp(() {
    base.rust = installFakeRust();
    UiPrefsStore.instance = UiPrefsStore(MemoryUiPrefsBackend());
  });

  Future<List<String>> open(WidgetTester tester, {void Function()? onClose}) async {
    final votes = <String>[];
    await base.openModal(tester, (close) => RebrandModal(onVote: votes.add, onClose: () {
      onClose?.call();
      close();
    }));
    return votes;
  }

  testWidgets('tells the user about the rebrand, the reason and what stays the same', (tester) async {
    await open(tester);
    expect(find.text(Rebrand.headline), findsOneWidget);
    expect(find.textContaining('A Godot Launcher'), findsNothing);
    expect(find.text(Rebrand.whyTitle), findsOneWidget);
    expect(find.text(Rebrand.sameTitle), findsOneWidget);
    expect(find.textContaining('easy to mix us up'), findsOneWidget);
    expect(find.text('Like'), findsOneWidget);
    expect(find.text('Dislike'), findsOneWidget);
  });

  testWidgets('a vote is reported once and then the buttons lock', (tester) async {
    final votes = await open(tester);
    expect(find.text(Rebrand.voteThanks), findsNothing);

    await tester.tap(find.byKey(const ValueKey('rebrand-vote:like')));
    await base.settle(tester);
    expect(votes, ['like']);
    expect(find.text(Rebrand.voteThanks), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('rebrand-vote:dislike')));
    await base.settle(tester);
    expect(votes, ['like']);
  });

  testWidgets('dislike is reported as dislike', (tester) async {
    final votes = await open(tester);
    await tester.tap(find.byKey(const ValueKey('rebrand-vote:dislike')));
    await base.settle(tester);
    expect(votes, ['dislike']);
  });

  testWidgets('Got it, the close button, Escape and the backdrop all close it', (tester) async {
    var closed = 0;
    await open(tester, onClose: () => closed++);
    await tester.tap(find.byKey(const ValueKey('rebrand-got-it')));
    await base.settle(tester);
    expect(closed, 1);

    await open(tester, onClose: () => closed++);
    await tester.tap(find.byKey(const ValueKey('rebrand-close')));
    await base.settle(tester);
    expect(closed, 2);

    await open(tester, onClose: () => closed++);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await base.settle(tester);
    expect(closed, 3);

    await open(tester, onClose: () => closed++);
    await tester.tapAt(const Offset(5, 5));
    await base.settle(tester);
    expect(closed, 4);
  });

  testWidgets('counts as an open dialog while shown and releases it on close', (tester) async {
    final before = GhModalEvents.openDialogs.value;
    await open(tester);
    expect(GhModalEvents.openDialogs.value, before + 1);
    await tester.tap(find.byKey(const ValueKey('rebrand-got-it')));
    await base.settle(tester);
    expect(GhModalEvents.openDialogs.value, before);
  });

  testWidgets('says it happens slowly and lands around v2.0', (tester) async {
    await open(tester);
    expect(find.textContaining('slowly'), findsOneWidget);
    expect(find.textContaining('v2.0'), findsOneWidget);
  });

  for (final size in const [Size(1100, 760), Size(1280, 720)]) {
    testWidgets('the vote buttons are visible without scrolling in a ${size.width.toInt()}x${size.height.toInt()} window', (tester) async {
      await base.openModal(tester, (close) => RebrandModal(onVote: (_) {}, onClose: close), size: size);
      final like = tester.getRect(find.byKey(const ValueKey('rebrand-vote:like')));
      final gotIt = tester.getRect(find.byKey(const ValueKey('rebrand-got-it')));
      expect(like.bottom, lessThanOrEqualTo(gotIt.top));
    });
  }

  testWidgets('fits a small window without overflowing', (tester) async {
    await base.openModal(tester, (close) => RebrandModal(onVote: (_) {}, onClose: close), size: const Size(420, 520));
    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('rebrand-got-it')), findsOneWidget);
  });
}
