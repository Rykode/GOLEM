import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:godothub/git/git_sidebar.dart';
import 'package:godothub/logic/settings_copy.dart';
import 'package:godothub/src/rust/api/types.dart';
import 'package:godothub/src/ui_prefs.dart';
import 'package:godothub/ui/core/i18n.dart';
import 'package:godothub/ui/feedback/toast.dart';
import 'package:material_ui/material_ui.dart';

import '../projects/project_actions_test.dart' as base;
import '../support/fake_git.dart';
import '../support/fake_rust.dart';
import '../titlebar_test.dart' show baseSettings;
import '../ui/i18n_setup.dart';

String g(String key) => ghTr('git:$key');

const oneFile = [GitChangedFile(path: 'enemy.gd', status: ' M')];

Finder labeled(String label) => find.byWidgetPredicate((w) => w is Semantics && w.properties.label == label).first;

Future<void> hover(WidgetTester tester, Finder target) async {
  final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
  await gesture.addPointer(location: Offset.zero);
  addTearDown(gesture.removePointer);
  await tester.pump();
  await gesture.moveTo(tester.getCenter(target));
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  late FakeRustApi rust;
  setUpAll(() async {
    await base.loadFont('Inter', ['assets/fonts/inter-latin.ttf']);
    await base.loadFont('MapleMono', ['assets/fonts/maple-mono-nf-400.ttf', 'assets/fonts/maple-mono-nf-500.ttf']);
  });
  setUp(setUpTestI18n);
  setUp(() {
    rust = installFakeRust();
    base.rust = rust;
    UiPrefsStore.instance = UiPrefsStore(MemoryUiPrefsBackend());
    GitSidebar.lastTab = GitTab.changes;
  });

  Future<FakeGitRepo> pump(WidgetTester tester, FakeGitRepo repo, {bool safe = true, bool undo = true, bool versionSnapshot = true}) async {
    repo.install(rust);
    await tester.pumpWidget(const SizedBox());
    await base.pumpHost(
      tester,
      settings: copySettings(baseSettings, setupComplete: true, gitSafeDiscard: safe, gitUndo: undo, gitVersionSnapshot: versionSnapshot),
      body: SizedBox(
        width: 360,
        height: 1000,
        child: GitSidebar(project: base.demo, onClose: () {}, onRefresh: () {}),
      ),
    );
    await base.settle(tester);
    return repo;
  }

  Future<void> discardRow(WidgetTester tester) async {
    await hover(tester, find.text('enemy.gd'));
    await tester.tap(labeled(g('discard_file')));
    await base.settle(tester);
  }

  GhToastItem? restoreToast() => ghToasts.toasts.where((t) => t.action?.label == g('restore_discarded')).firstOrNull;

  group('safe discard', () {
    testWidgets("discard shows a 'Restore' toast for 10 s and Restore puts the files back", (tester) async {
      final repo = await pump(tester, FakeGitRepo(files: oneFile));
      await discardRow(tester);
      expect(repo.calls, contains('discard-safe:enemy.gd'));
      expect(repo.calls, isNot(contains('discard:enemy.gd')), reason: 'the old command is not used');
      final toast = restoreToast();
      expect(toast, isNotNull);
      expect(find.text(g('restore_discarded')), findsOneWidget);

      // base.settle already let 1.2 s pass.
      await tester.pump(const Duration(seconds: 8));
      expect(restoreToast(), isNotNull, reason: 'still there after about 9 s');
      await tester.pump(const Duration(milliseconds: 1500));
      expect(restoreToast(), isNull, reason: 'gone after 10 s');
    });

    testWidgets('tapping Restore restores the snapshot', (tester) async {
      final repo = await pump(tester, FakeGitRepo(files: oneFile));
      await discardRow(tester);
      await tester.tap(find.text(g('restore_discarded')));
      await base.settle(tester);
      expect(repo.calls, contains('restore:snap1'));
      await base.drainToasts(tester);
    });

    testWidgets('there is no confirm step, the toast is the safety net', (tester) async {
      await pump(tester, FakeGitRepo(files: oneFile));
      await discardRow(tester);
      expect(find.text(g('discard_dialog_title')), findsNothing);
      await base.drainToasts(tester);
    });

    testWidgets('discard all goes through the snapshot and not through a stash', (tester) async {
      final repo = await pump(tester, FakeGitRepo(files: oneFile));
      await tester.tap(find.byKey(const ValueKey('git-tab-changes')), buttons: kSecondaryButton);
      await base.settle(tester, 4);
      await tester.tap(find.text(g('discard_all')));
      await base.settle(tester);
      expect(repo.calls, contains('discard-safe:'));
      expect(repo.calls, isNot(contains('stash')));
      expect(restoreToast(), isNotNull);
      await base.drainToasts(tester);
    });

    testWidgets('nothing to restore means a plain toast without the button', (tester) async {
      final repo = FakeGitRepo(files: oneFile)..nextSnapshotId = '';
      await pump(tester, repo);
      await discardRow(tester);
      expect(repo.calls, contains('discard-safe:enemy.gd'));
      expect(restoreToast(), isNull);
      await base.drainToasts(tester);
    });

    testWidgets('with gitSafeDiscard off the old confirm-and-delete behaviour remains', (tester) async {
      final repo = await pump(tester, FakeGitRepo(files: oneFile), safe: false);
      await discardRow(tester);
      expect(repo.calls, isNot(contains('discard:enemy.gd')), reason: 'asks first');
      await tester.tap(find.text(g('discard_file')).last);
      await base.settle(tester);
      expect(repo.calls, contains('discard:enemy.gd'));
      expect(repo.calls.any((c) => c.startsWith('discard-safe')), isFalse);
      expect(restoreToast(), isNull);
      await base.drainToasts(tester);
    });

    testWidgets('the history sheet lists saved discards with a Restore button', (tester) async {
      final repo = await pump(
        tester,
        FakeGitRepo(
          files: oneFile,
          snapshots: const [DiscardSnapshot(id: '1790000000', label: 'Discarded 3 file(s)', timestamp: 1790000000, fileCount: 3)],
        ),
      );
      await tester.tap(find.byKey(const ValueKey('git-more-menu')));
      await base.settle(tester, 4);
      await tester.tap(find.text(g('history_of_actions')));
      await base.settle(tester, 4);
      expect(find.text(g('history_discarded')), findsOneWidget);
      expect(find.text(ghTr('file_count', count: 3)), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('git-snapshot-restore-1790000000')));
      await base.settle(tester);
      expect(repo.calls, contains('restore:1790000000'));
      await base.drainToasts(tester);
    });

    testWidgets('the history sheet shows no discard section when Safe discard is off', (tester) async {
      final repo = await pump(
        tester,
        FakeGitRepo(
          files: oneFile,
          snapshots: const [DiscardSnapshot(id: '1', label: 'x', timestamp: 1790000000, fileCount: 1)],
        ),
        safe: false,
      );
      await tester.tap(find.byKey(const ValueKey('git-more-menu')));
      await base.settle(tester, 4);
      await tester.tap(find.text(g('history_of_actions')));
      await base.settle(tester, 4);
      expect(find.text(g('history_discarded')), findsNothing);
      expect(repo.calls, isNot(contains('snapshots')));
    });

    Future<void> openMenu(WidgetTester tester) async {
      await tester.tap(find.byKey(const ValueKey('git-more-menu')));
      await base.settle(tester, 4);
    }

    testWidgets('with Undo off and Safe discard on the history item is there and shows only the discards', (tester) async {
      final repo = await pump(
        tester,
        FakeGitRepo(
          files: oneFile,
          reflog: [FakeGitRepo.reflogEntry(0)],
          snapshots: const [DiscardSnapshot(id: '1', label: 'x', timestamp: 1790000000, fileCount: 2)],
        ),
        undo: false,
      );
      await openMenu(tester);
      expect(find.text(g('history_of_actions')), findsOneWidget);
      await tester.tap(find.text(g('history_of_actions')));
      await base.settle(tester, 4);
      expect(find.text(g('history_discarded')), findsOneWidget);
      expect(find.byKey(const ValueKey('git-snapshot-restore-1')), findsOneWidget);
      expect(find.byKey(const ValueKey('git-history-undo')), findsNothing);
      expect(find.text(g('history_empty')), findsNothing);
      expect(repo.calls, isNot(contains('reflog')));
    });

    testWidgets('with Undo on and Safe discard off the history item is there and shows only the reflog', (tester) async {
      await pump(tester, FakeGitRepo(files: oneFile, reflog: [FakeGitRepo.reflogEntry(0)]), safe: false);
      await openMenu(tester);
      await tester.tap(find.text(g('history_of_actions')));
      await base.settle(tester, 4);
      expect(find.byKey(const ValueKey('git-history-undo')), findsOneWidget);
      expect(find.text(g('history_discarded')), findsNothing);
    });

    testWidgets('with both off there is no history item', (tester) async {
      await pump(tester, FakeGitRepo(files: oneFile), safe: false, undo: false, versionSnapshot: false);
      await openMenu(tester);
      expect(find.text(g('history_of_actions')), findsNothing);
    });
  });
}
