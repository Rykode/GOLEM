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

  Future<void> open(WidgetTester tester, {void Function()? onClose}) async {
    await base.openModal(tester, (close) => RebrandModal(onClose: () {
      onClose?.call();
      close();
    }));
  }

  testWidgets('tells the user about the rebrand, the reason and what stays the same', (tester) async {
    await open(tester);
    expect(find.text(Rebrand.headline), findsOneWidget);
    expect(find.textContaining('A Godot Launcher'), findsNothing);
    expect(find.text(Rebrand.whyTitle), findsOneWidget);
    expect(find.text(Rebrand.sameTitle), findsOneWidget);
    expect(find.textContaining('easy to mix us up'), findsOneWidget);
    expect(find.text('Like'), findsNothing);
    expect(find.text('Dislike'), findsNothing);
  });

  testWidgets('Got it, Escape and the backdrop all close it', (tester) async {
    var closed = 0;
    await open(tester, onClose: () => closed++);
    await tester.tap(find.byKey(const ValueKey('rebrand-got-it')));
    await base.settle(tester);
    expect(closed, 1);

    await open(tester, onClose: () => closed++);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await base.settle(tester);
    expect(closed, 2);

    await open(tester, onClose: () => closed++);
    await tester.tapAt(const Offset(5, 5));
    await base.settle(tester);
    expect(closed, 3);
    expect(find.byKey(const ValueKey('rebrand-close')), findsNothing);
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

  testWidgets('fits a small window without overflowing', (tester) async {
    await base.openModal(tester, (close) => RebrandModal(onClose: close), size: const Size(420, 520));
    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('rebrand-got-it')), findsOneWidget);
  });
}
