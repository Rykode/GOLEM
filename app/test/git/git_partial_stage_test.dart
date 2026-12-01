import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:godothub/api/events.dart';
import 'package:godothub/git/git_sidebar.dart';
import 'package:godothub/logic/settings_copy.dart';
import 'package:godothub/shell/git_sidebar_overlay.dart';
import 'package:godothub/src/rust/api/types.dart';
import 'package:godothub/src/ui_prefs.dart';
import 'package:godothub/ui/core/i18n.dart';
import 'package:material_ui/material_ui.dart';

import '../projects/project_actions_test.dart' as base;
import '../support/fake_git.dart';
import '../support/fake_rust.dart';
import '../titlebar_test.dart' show baseSettings;
import '../ui/i18n_setup.dart';

const origin = [GitRemoteInfo(name: 'origin', webUrl: 'https://github.com/me/game', repoName: 'me/game')];

String g(String key, [Map<String, Object?> args = const {}]) => ghTr('git:$key', args: args);

GitDiffLine l(String kind, String content) => GitDiffLine(kind: kind, content: content);

const lineHeaderA = '@@ -2,3 +2,3 @@';

GitDiffHunk hunkA() => GitDiffHunk(
  oldStart: 2,
  oldLines: 3,
  newStart: 2,
  newLines: 3,
  lines: [l('context', 'a'), l('delete', 'b'), l('add', 'B'), l('context', 'c')],
);

GitDiffHunk hunkB() => GitDiffHunk(
  oldStart: 20,
  oldLines: 3,
  newStart: 20,
  newLines: 3,
  lines: [l('context', 'x'), l('delete', 'y'), l('add', 'Y'), l('context', 'z')],
);

/// What git prints for the first hunk when it is staged whole.
const patchA = 'diff --git a/player.gd b/player.gd\n--- a/player.gd\n+++ b/player.gd\n$lineHeaderA\n a\n-b\n+B\n c\n';

Widget sidebar({double width = 1000, double scale = 1, TextDirection direction = TextDirection.ltr, double listWidth = 360}) => Builder(
  builder: (context) => MediaQuery(
    data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
    child: Directionality(
      textDirection: direction,
      child: SizedBox(
        width: width,
        height: 1000,
        child: GitSidebar(
          project: base.demo,
          onClose: () {},
          onRefresh: () {},
          layout: GitSidebarLayout(expanded: true, canExpand: true, listWidth: listWidth),
        ),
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
    double width = 1000,
    double scale = 1,
    TextDirection direction = TextDirection.ltr,
    double listWidth = 360,
  }) async {
    repo.install(rust);
    await tester.pumpWidget(const SizedBox());
    await base.pumpHost(
      tester,
      settings: copySettings(baseSettings, setupComplete: true),
      body: sidebar(width: width, scale: scale, direction: direction, listWidth: listWidth),
    );
    await base.settle(tester);
    return repo;
  }

  FakeGitRepo unstagedRepo() => FakeGitRepo(
    files: const [GitChangedFile(path: 'player.gd', status: ' M')],
    remotes: origin,
  )..diff = GitDiffResult(hunks: [hunkA(), hunkB()]);

  /// Makes the fake behave like git for a forward patch of the first hunk: the file is now partly staged.
  void partialAfterFirstHunk(FakeGitRepo repo) {
    repo.onStagePatch = (patch, reverse) {
      if (reverse) return;
      repo.files = const [GitChangedFile(path: 'player.gd', status: 'MM')];
      repo.stagedDiff = GitDiffResult(hunks: [hunkA()]);
      repo.diff = GitDiffResult(hunks: [hunkB()]);
    };
  }

  Future<void> open(WidgetTester tester, String key) async {
    await tester.tap(find.byKey(ValueKey(key)));
    await base.settle(tester);
  }

  Future<void> tick(WidgetTester tester, String key) async {
    await tester.tap(find.byKey(ValueKey(key)));
    await tester.pump();
  }

  Finder apply(int count, {bool staged = false}) => find.text(g(staged ? 'partial_unstage' : 'partial_stage', {'count': '$count'}));

  group('partial staging in the diff pane', () {
    testWidgets('a hunk checkbox stages that hunk and the Changes row then shows the partial state', (tester) async {
      final repo = unstagedRepo();
      partialAfterFirstHunk(repo);
      await pump(tester, repo);
      await open(tester, 'u:player.gd');
      expect(repo.diffSides, ['unstaged:player.gd']);
      expect(apply(0), findsOneWidget);

      await tick(tester, 'git-hunk-0');
      expect(apply(2), findsOneWidget, reason: 'a hunk selects its deletion and its addition');
      await tester.tap(find.byKey(const ValueKey('git-partial-apply')));
      await base.settle(tester);
      await base.drainToasts(tester);

      expect(repo.patches, [patchA]);
      expect(repo.calls, contains('patch:forward'));
      // MM: one row in each group, each showing M, and the pane stays on the changes that are still unstaged.
      expect(find.byKey(const ValueKey('s:player.gd')), findsOneWidget);
      expect(find.byKey(const ValueKey('u:player.gd')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('s:player.gd')), matching: find.text('M')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('u:player.gd')), matching: find.text('M')), findsOneWidget);
      expect(repo.diffSides.last, 'unstaged:player.gd');
      expect(find.byKey(const ValueKey('git-hunk-0')), findsOneWidget);
      expect(find.text('y'), findsOneWidget, reason: 'the second hunk is still listed');
      expect(find.text('b'), findsNothing, reason: 'the first one is staged now');
      expect(apply(0), findsOneWidget, reason: 'the selection was cleared');
    });

    testWidgets('a line checkbox stages only that line, with the unselected deletion kept as context', (tester) async {
      final repo = unstagedRepo();
      await pump(tester, repo);
      await open(tester, 'u:player.gd');
      // Rows: 0 header, 1 a, 2 -b, 3 +B, 4 c.
      await tick(tester, 'git-line-3');
      expect(apply(1), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('git-partial-apply')));
      await base.settle(tester);
      await base.drainToasts(tester);
      expect(
        repo.patches.single,
        'diff --git a/player.gd b/player.gd\n--- a/player.gd\n+++ b/player.gd\n@@ -2,3 +2,4 @@\n a\n b\n+B\n c\n',
      );
    });

    testWidgets('a half ticked hunk shows as mixed and ticking it takes the rest', (tester) async {
      await pump(tester, unstagedRepo());
      await open(tester, 'u:player.gd');
      await tick(tester, 'git-line-2');
      expect(apply(1), findsOneWidget);
      await tick(tester, 'git-hunk-0');
      expect(apply(2), findsOneWidget);
      await tick(tester, 'git-hunk-0');
      expect(apply(0), findsOneWidget);
    });

    testWidgets('Unstage selected works on the staged side of a partly staged file', (tester) async {
      final repo =
          FakeGitRepo(
              files: const [GitChangedFile(path: 'player.gd', status: 'MM')],
              remotes: origin,
            )
            ..diff = GitDiffResult(hunks: [hunkB()])
            ..stagedDiff = GitDiffResult(hunks: [hunkA()]);
      await pump(tester, repo);
      await open(tester, 's:player.gd');
      expect(repo.diffSides, ['staged:player.gd']);
      expect(find.text('b'), findsOneWidget);
      expect(find.text('y'), findsNothing);
      expect(find.text(g('partial_side_staged')), findsOneWidget);

      await tick(tester, 'git-hunk-0');
      expect(apply(2, staged: true), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('git-partial-apply')));
      await base.settle(tester);
      await base.drainToasts(tester);
      expect(repo.calls, contains('patch:reverse'));
      expect(repo.patches.single, patchA, reason: 'a whole staged hunk is reversed as is');
    });

    testWidgets('unstaging one line keeps the other staged lines as context', (tester) async {
      final repo = FakeGitRepo(
        files: const [GitChangedFile(path: 'player.gd', status: 'M ')],
        remotes: origin,
      )..stagedDiff = GitDiffResult(hunks: [hunkA()]);
      await pump(tester, repo);
      await open(tester, 's:player.gd');
      await tick(tester, 'git-line-2');
      await tester.tap(find.byKey(const ValueKey('git-partial-apply')));
      await base.settle(tester);
      await base.drainToasts(tester);
      // Only the deletion is unstaged: the added B stays in the index as context.
      expect(repo.patches.single, endsWith('@@ -2,4 +2,3 @@\n a\n-b\n B\n c\n'));
    });

    testWidgets('selection survives a diff reload that brings the same diff', (tester) async {
      final repo = unstagedRepo();
      await pump(tester, repo);
      await open(tester, 'u:player.gd');
      await tick(tester, 'git-line-3');
      expect(apply(1), findsOneWidget);
      final loads = repo.calls.where((c) => c == 'diff:player.gd').length;

      rust.emit(fakeEvent(AppEventKind.gitProjectChanged));
      await base.settle(tester);
      expect(repo.calls.where((c) => c == 'diff:player.gd').length, loads + 1, reason: 'it was reloaded');
      expect(apply(1), findsOneWidget);
      expect(find.text(g('partial_stale')), findsNothing);
    });

    testWidgets('after a patch the boxes stay off until the new diff lands, then work on it', (tester) async {
      // Already partly staged, so staging another hunk leaves the status alone and the pane reloads silently.
      final repo = FakeGitRepo(
        files: const [GitChangedFile(path: 'player.gd', status: 'MM')],
        remotes: origin,
      )..diff = GitDiffResult(hunks: [hunkA(), hunkB()]);
      repo.onStagePatch = (patch, reverse) => repo.diff = GitDiffResult(hunks: [hunkB()]);
      await pump(tester, repo);
      await open(tester, 'u:player.gd');
      await tick(tester, 'git-hunk-0');
      expect(apply(2), findsOneWidget);

      // The reload that follows the patch is held back, so the pane still shows the diff from before it.
      repo.diffSideGate = Completer<void>();
      await tester.tap(find.byKey(const ValueKey('git-partial-apply')));
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(repo.patches, [patchA]);
      expect(apply(0), findsOneWidget, reason: 'the ticks were cleared');
      await tick(tester, 'git-line-8');
      expect(apply(0), findsOneWidget, reason: 'a tick on rows that are about to change is ignored');
      await tester.tap(find.byKey(const ValueKey('git-partial-apply')));
      await tester.pump();
      expect(repo.patches.length, 1, reason: 'and so is the apply button');

      repo.diffSideGate!.complete();
      repo.diffSideGate = null;
      await base.settle(tester);
      await base.drainToasts(tester);
      await tick(tester, 'git-hunk-0');
      expect(apply(2), findsOneWidget, reason: 'the boxes work again on the new diff');
    });

    testWidgets('a patch that finishes after the pane moved to another file does not touch the new file', (tester) async {
      final repo = FakeGitRepo(
        files: const [
          GitChangedFile(path: 'player.gd', status: ' M'),
          GitChangedFile(path: 'enemy.gd', status: ' M'),
        ],
        remotes: origin,
      )..diff = GitDiffResult(hunks: [hunkA(), hunkB()]);
      await pump(tester, repo);
      await open(tester, 'u:player.gd');
      await tick(tester, 'git-line-3');
      repo.patchGate = Completer<void>();
      await tester.tap(find.byKey(const ValueKey('git-partial-apply')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('u:enemy.gd')));
      await base.settle(tester);

      repo.patchGate!.complete();
      repo.patchGate = null;
      await base.settle(tester);
      await base.drainToasts(tester);
      expect(repo.diffSides.last, 'unstaged:enemy.gd');
      await tick(tester, 'git-line-3');
      expect(apply(1), findsOneWidget, reason: 'the other file is not stuck waiting for a reload');
    });

    testWidgets('a diff that changed on disk drops the selection and says so', (tester) async {
      final repo = unstagedRepo();
      await pump(tester, repo);
      await open(tester, 'u:player.gd');
      await tick(tester, 'git-line-3');
      expect(apply(1), findsOneWidget);

      repo.diff = GitDiffResult(
        hunks: [
          GitDiffHunk(
            oldStart: 2,
            oldLines: 3,
            newStart: 2,
            newLines: 3,
            lines: [l('context', 'a'), l('delete', 'b'), l('add', 'CHANGED'), l('context', 'c')],
          ),
        ],
      );
      rust.emit(fakeEvent(AppEventKind.gitProjectChanged));
      await base.settle(tester);
      expect(find.text('CHANGED'), findsOneWidget);
      expect(apply(0), findsOneWidget);
      expect(find.text(g('partial_stale')), findsOneWidget);
      expect(repo.patches, isEmpty);
    });

    testWidgets('a patch git refuses reloads the diff and clears nothing silently', (tester) async {
      final repo = unstagedRepo()..patchError = 'the patch does not apply';
      await pump(tester, repo);
      await open(tester, 'u:player.gd');
      await tick(tester, 'git-hunk-0');
      final loads = repo.calls.where((c) => c == 'diff:player.gd').length;
      await tester.tap(find.byKey(const ValueKey('git-partial-apply')));
      await base.settle(tester);
      expect(repo.calls, contains('patch:forward'));
      expect(repo.calls.where((c) => c == 'diff:player.gd').length, loads + 1, reason: 'reloaded after the failure');
      expect(find.text('the patch does not apply'), findsOneWidget);
      await base.drainToasts(tester);
    });

    testWidgets('an untracked, added, deleted or binary file gets a note instead of checkboxes', (tester) async {
      Future<void> check(String status, GitDiffResult diff, String note, {String side = 'u'}) async {
        final repo =
            FakeGitRepo(
                files: [GitChangedFile(path: 'player.gd', status: status)],
                remotes: origin,
              )
              ..diff = diff
              ..stagedDiff = diff;
        await pump(tester, repo);
        await open(tester, '$side:player.gd');
        expect(find.text(g(note)), findsOneWidget, reason: status);
        expect(find.byKey(const ValueKey('git-partial-apply')), findsNothing, reason: status);
        expect(find.byKey(const ValueKey('git-hunk-0')), findsNothing, reason: status);
      }

      await check('??', const GitDiffResult(hunks: []), 'partial_refused_untracked');
      await check('A ', GitDiffResult(hunks: [hunkA()]), 'partial_refused_added', side: 's');
      await check(' D', GitDiffResult(hunks: [hunkA()]), 'partial_refused_deleted');
      await check('R ', GitDiffResult(hunks: [hunkA()]), 'partial_refused_renamed', side: 's');
      await check(' M', const GitDiffResult(hunks: []), 'partial_refused_no_text');
    });

    testWidgets('the popup diff of a staged row shows the staged side', (tester) async {
      final repo =
          FakeGitRepo(
              files: const [GitChangedFile(path: 'player.gd', status: 'MM')],
              remotes: origin,
            )
            ..diff = GitDiffResult(hunks: [hunkB()])
            ..stagedDiff = GitDiffResult(hunks: [hunkA()]);
      repo.install(rust);
      await tester.pumpWidget(const SizedBox());
      await base.pumpHost(
        tester,
        settings: copySettings(baseSettings, setupComplete: true),
        body: SizedBox(
          width: 360,
          height: 1000,
          child: GitSidebar(project: base.demo, onClose: () {}, onRefresh: () {}),
        ),
      );
      await base.settle(tester);
      await tester.tap(find.byKey(const ValueKey('s:player.gd')));
      await base.settle(tester);
      expect(repo.diffSides, ['staged:player.gd']);
    });

    testWidgets('the checkboxes and bar fit at 280 px, 1.3x text and right-to-left', (tester) async {
      for (final direction in TextDirection.values) {
        final repo = unstagedRepo();
        await pump(tester, repo, width: 700, scale: 1.3, direction: direction, listWidth: 280);
        await open(tester, 'u:player.gd');
        await tick(tester, 'git-hunk-0');
        expect(tester.takeException(), isNull, reason: '$direction');
        expect(find.byKey(const ValueKey('git-partial-apply')), findsOneWidget);
      }
    });
  });
}
