import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:godothub/git/git_controller.dart' show gitUndoOfferDuration;
import 'package:godothub/git/git_sidebar.dart';
import 'package:godothub/logic/settings_copy.dart';
import 'package:godothub/src/rust/api/events.dart' show AppEventKind;
import 'package:godothub/src/rust/api/types.dart';
import 'package:godothub/src/ui_prefs.dart';
import 'package:godothub/ui/core/button.dart';
import 'package:godothub/ui/core/i18n.dart';

import '../projects/project_actions_test.dart' as base;
import '../support/fake_git.dart';
import '../support/fake_rust.dart';
import '../titlebar_test.dart' show baseSettings;
import '../ui/i18n_setup.dart';

const origin = [GitRemoteInfo(name: 'origin', webUrl: 'https://github.com/me/game', repoName: 'me/game')];
const changed = [GitChangedFile(path: 'a.gd', status: ' M')];

String g(String key) => ghTr('git:$key');

Finder get commitField => find.descendant(of: find.byKey(const ValueKey('git-commit-message')), matching: find.byType(TextField));

GitLogEntry entryCommit(int i) => GitLogEntry(
  hash: 'c$i'.padRight(40, '0'),
  parents: [if (i > 0) 'c${i - 1}'.padRight(40, '0')],
  message: 'Commit $i',
  author: 'Ryko',
  date: '2026-11-0${i % 9 + 1}',
);

Finder get undoBar => find.byKey(const ValueKey('git-undo-bar'));

Finder get undoButton => find.byKey(const ValueKey('git-undo-button'));

Widget sidebar({double width = 360, double scale = 1, TextDirection direction = TextDirection.ltr}) => Builder(
  builder: (context) => MediaQuery(
    data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
    child: Directionality(
      textDirection: direction,
      child: SizedBox(
        width: width,
        height: 1000,
        child: GitSidebar(project: base.demo, onClose: () {}, onRefresh: () {}),
      ),
    ),
  ),
);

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

  Future<FakeGitRepo> pump(
    WidgetTester tester,
    FakeGitRepo repo, {
    bool undo = true,
    bool safeDiscard = true,
    bool versionSnapshot = true,
    double width = 360,
    double scale = 1,
    TextDirection direction = TextDirection.ltr,
  }) async {
    repo.install(rust);
    await tester.pumpWidget(const SizedBox());
    await base.pumpHost(
      tester,
      settings: copySettings(
        baseSettings,
        setupComplete: true,
        gitUndo: undo,
        gitSafeDiscard: safeDiscard,
        gitVersionSnapshot: versionSnapshot,
      ),
      body: sidebar(width: width, scale: scale, direction: direction),
    );
    await base.settle(tester);
    return repo;
  }

  Future<void> commitWith(WidgetTester tester, String message) async {
    await tester.enterText(commitField, message);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('git-commit-button')));
    await base.settle(tester);
  }

  FakeGitRepo repoWithHistory() => FakeGitRepo(
    files: changed,
    remotes: origin,
    aheadBehind: GitAheadBehind(ahead: BigInt.one, behind: BigInt.zero),
    commits: [entryCommit(1), entryCommit(0)],
    reflog: [
      FakeGitRepo.reflogEntry(0, message: 'before'),
      FakeGitRepo.reflogEntry(1, message: 'first'),
    ],
  );

  Future<void> openHistory(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('git-more-menu')));
    await base.settle(tester, 4);
    await tester.tap(find.text(g('history_of_actions')));
    await base.settle(tester, 4);
  }

  group('undo bar', () {
    testWidgets("shows 'Undo commit' after committing and restores", (tester) async {
      final repo = await pump(tester, repoWithHistory());
      expect(undoBar, findsNothing);
      await commitWith(tester, 'Add jump');
      expect(undoBar, findsOneWidget);
      expect(find.descendant(of: undoBar, matching: find.text('Add jump')), findsOneWidget);
      expect(find.descendant(of: undoButton, matching: find.text(g('undo_action_commit'))), findsOneWidget);
      await tester.tap(undoButton);
      await base.settle(tester);
      expect(repo.calls, contains('undo:HEAD@{0}'));
      expect(undoBar, findsNothing);
      expect(find.text(g('undo_action_done')), findsOneWidget);
      await base.drainToasts(tester);
    });

    testWidgets('hides itself after 30 seconds', (tester) async {
      await pump(tester, repoWithHistory());
      await commitWith(tester, 'Add jump');
      expect(undoBar, findsOneWidget);
      await tester.pump(gitUndoOfferDuration - const Duration(seconds: 3));
      expect(undoBar, findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
      expect(undoBar, findsNothing);
      await base.drainToasts(tester);
    });

    testWidgets('goes away at the next action', (tester) async {
      final repo = await pump(tester, repoWithHistory());
      await commitWith(tester, 'Add jump');
      expect(undoBar, findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('git-sync-button')));
      await base.settle(tester);
      expect(undoBar, findsNothing);
      expect(repo.calls.where((c) => c.startsWith('undo')), isEmpty);
      await base.drainToasts(tester);
    });

    testWidgets('is hidden when gitUndo is off and nothing reads the history', (tester) async {
      final repo = await pump(tester, repoWithHistory(), undo: false, safeDiscard: false, versionSnapshot: false);
      await commitWith(tester, 'Add jump');
      expect(repo.calls, contains('commit:Add jump'));
      expect(undoBar, findsNothing);
      expect(repo.calls, isNot(contains('reflog')));
      await tester.tap(find.byKey(const ValueKey('git-more-menu')));
      await base.settle(tester, 4);
      expect(find.text(g('history_of_actions')), findsNothing);
      await base.drainToasts(tester);
    });

    testWidgets('does nothing when the history changed since it was offered', (tester) async {
      final repo = await pump(tester, repoWithHistory());
      await commitWith(tester, 'Add jump');
      repo.reflog = [FakeGitRepo.reflogEntry(7, message: 'another tool committed', reversible: true)];
      await tester.tap(undoButton);
      await base.settle(tester);
      expect(repo.calls.where((c) => c.startsWith('undo:')), isEmpty);
      expect(find.text(g('undo_stale')), findsOneWidget);
      await base.drainToasts(tester);
    });

    testWidgets('drops the offer when another tool moved HEAD', (tester) async {
      final repo = await pump(tester, repoWithHistory());
      await commitWith(tester, 'Add jump');
      expect(undoBar, findsOneWidget);
      repo.reflog = [FakeGitRepo.reflogEntry(7, message: 'another tool committed', reversible: true)];
      rust.emit(fakeEvent(AppEventKind.gitProjectChanged));
      await base.settle(tester);
      expect(undoBar, findsNothing);
      await base.drainToasts(tester);
    });

    testWidgets('keeps the offer when the change event is our own commit', (tester) async {
      await pump(tester, repoWithHistory());
      await commitWith(tester, 'Add jump');
      rust.emit(fakeEvent(AppEventKind.gitProjectChanged));
      await base.settle(tester);
      expect(undoBar, findsOneWidget);
      await base.drainToasts(tester);
    });

    testWidgets('a failed commit offers nothing', (tester) async {
      final repo = await pump(tester, repoWithHistory()..commitError = 'hook failed');
      await commitWith(tester, 'Add jump');
      expect(undoBar, findsNothing);
      expect(repo.calls, isNot(contains('reflog')));
      await base.drainToasts(tester);
    });

    testWidgets('a pushed commit is not offered', (tester) async {
      final repo = await pump(tester, repoWithHistory());
      await commitWith(tester, 'Add jump');
      expect(undoBar, findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('git-sync-button')));
      await base.settle(tester);
      expect(repo.calls, contains('push'));
      expect(undoBar, findsNothing);
      expect(repo.reflog.first.reversible, isFalse);
      await base.drainToasts(tester);
    });
  });

  group('history of actions', () {
    testWidgets('lists the entries and undoes the newest from the sheet', (tester) async {
      final repo = await pump(
        tester,
        FakeGitRepo(
          remotes: origin,
          commits: [entryCommit(1)],
          reflog: [
            FakeGitRepo.reflogEntry(0, message: 'newest', reversible: true),
            FakeGitRepo.reflogEntry(1, action: ReflogAction.checkout, message: 'moving from a to b'),
          ],
        ),
      );
      await openHistory(tester);
      expect(find.text('newest'), findsOneWidget);
      expect(find.text('moving from a to b'), findsOneWidget);
      expect(find.byKey(const ValueKey('git-history-undo')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('git-history-undo')));
      await base.settle(tester);
      expect(repo.calls, contains('undo:HEAD@{0}'));
      expect(find.byKey(const ValueKey('git-history-undo')), findsNothing);
      await base.drainToasts(tester);
    });

    testWidgets('a pushed commit shows a disabled undo with the reason', (tester) async {
      final repo = await pump(
        tester,
        FakeGitRepo(
          remotes: origin,
          reflog: [FakeGitRepo.reflogEntry(0, message: 'already pushed')],
        ),
      );
      await openHistory(tester);
      final button = tester.widget<GhButton>(find.byKey(const ValueKey('git-history-undo')));
      expect(button.onPressed, isNull);
      expect(find.text(g('undo_blocked_hint')), findsOneWidget);
      expect(repo.calls.where((c) => c.startsWith('undo:')), isEmpty);
    });

    testWidgets('a stale undo keeps the sheet open with a message', (tester) async {
      final repo = await pump(
        tester,
        FakeGitRepo(
          remotes: origin,
          reflog: [
            FakeGitRepo.reflogEntry(0, message: 'newest', reversible: true),
            FakeGitRepo.reflogEntry(1, message: 'older'),
          ],
        ),
      );
      await openHistory(tester);
      repo.reflog = [FakeGitRepo.reflogEntry(7, message: 'another tool committed', reversible: true)];
      await tester.tap(find.byKey(const ValueKey('git-history-undo')));
      await base.settle(tester);
      expect(repo.calls.where((c) => c.startsWith('undo:')), isEmpty);
      expect(find.byKey(const ValueKey('git-history-undo')), findsOneWidget);
      expect(find.byKey(const ValueKey('git-undo-error')), findsOneWidget);
      expect(find.text(g('undo_stale')), findsOneWidget);
      await base.drainToasts(tester);
    });

    testWidgets('a failed undo shows the reason in the sheet', (tester) async {
      final repo = await pump(
        tester,
        FakeGitRepo(
          remotes: origin,
          reflog: [
            FakeGitRepo.reflogEntry(0, message: 'newest', reversible: true),
            FakeGitRepo.reflogEntry(1, message: 'older'),
          ],
        ),
      );
      // The core refuses (for example a half-done merge) even though the history matches.
      rust.on('crateApiGitGitUndo', ({required String path, required String entryId, required String expectedHash}) async {
        repo.calls.add('undo:$entryId');
        throw 'A merge is in progress.';
      });
      await openHistory(tester);
      await tester.tap(find.byKey(const ValueKey('git-history-undo')));
      await base.settle(tester);
      expect(find.byKey(const ValueKey('git-history-undo')), findsOneWidget);
      expect(find.textContaining('A merge is in progress.'), findsOneWidget);
      await base.drainToasts(tester);
    });

    testWidgets('an empty history says so', (tester) async {
      await pump(tester, FakeGitRepo(remotes: origin));
      await openHistory(tester);
      expect(find.text(g('history_empty')), findsOneWidget);
    });
  });

  const variants = <String, ({double width, double scale, TextDirection direction})>{
    '280 px': (width: 280, scale: 1, direction: TextDirection.ltr),
    'font scale 1.3': (width: 360, scale: 1.3, direction: TextDirection.ltr),
    'right-to-left': (width: 360, scale: 1, direction: TextDirection.rtl),
  };
  for (final entry in variants.entries) {
    testWidgets('the undo bar with a long message does not overflow at ${entry.key}', (tester) async {
      final v = entry.value;
      await pump(tester, repoWithHistory(), width: v.width, scale: v.scale, direction: v.direction);
      await commitWith(tester, 'A very long commit message that cannot possibly fit on one line of a narrow panel');
      expect(undoBar, findsOneWidget);
      expect(tester.takeException(), isNull);
      await openHistory(tester);
      expect(tester.takeException(), isNull);
      await base.drainToasts(tester);
    });
  }
}
