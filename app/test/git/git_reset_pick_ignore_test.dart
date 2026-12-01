import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:godothub/git/git_sidebar.dart';
import 'package:godothub/logic/git_ignore_patterns.dart';
import 'package:godothub/logic/settings_copy.dart';
import 'package:godothub/src/rust/api/types.dart';
import 'package:godothub/src/ui_prefs.dart';
import 'package:godothub/ui/core/i18n.dart';
import 'package:godothub/ui/feedback/confirm_dialog.dart';

import '../projects/project_actions_test.dart' as base;
import '../support/fake_git.dart';
import '../support/fake_rust.dart';
import '../titlebar_test.dart' show baseSettings;
import '../ui/i18n_setup.dart';

const origin = [GitRemoteInfo(name: 'origin', webUrl: 'https://github.com/me/game', repoName: 'me/game')];

String g(String key, [Map<String, Object?> args = const {}]) => ghTr('git:$key', args: args);

String hash(int i) => 'c$i'.padRight(40, '0');

GitLogEntry entryCommit(int i) =>
    GitLogEntry(hash: hash(i), parents: [if (i > 0) hash(i - 1)], message: 'Commit $i', author: 'Ryko', date: '2026-11-0${i % 9 + 1}');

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

Finder get dialog => find.byType(GhConfirmDialog);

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
    GitSidebar.lastTab = GitTab.history;
  });

  Future<FakeGitRepo> pump(
    WidgetTester tester,
    FakeGitRepo repo, {
    bool undo = true,
    bool safe = true,
    double width = 360,
    double scale = 1,
    TextDirection direction = TextDirection.ltr,
  }) async {
    repo.install(rust);
    await tester.pumpWidget(const SizedBox());
    await base.pumpHost(
      tester,
      settings: copySettings(baseSettings, setupComplete: true, gitUndo: undo, gitSafeDiscard: safe),
      body: sidebar(width: width, scale: scale, direction: direction),
    );
    await base.settle(tester);
    return repo;
  }

  Future<void> rightClick(WidgetTester tester, Finder target) async {
    final gesture = await tester.startGesture(tester.getCenter(target), kind: PointerDeviceKind.mouse, buttons: kSecondaryMouseButton);
    await gesture.up();
    await base.settle(tester, 4);
  }

  FakeGitRepo repoWith({List<GitChangedFile> files = const [], MergeResult? sequence, GitIdentity? identity}) => FakeGitRepo(
    files: files,
    remotes: origin,
    commits: [entryCommit(2), entryCommit(1), entryCommit(0)],
    reflog: [
      FakeGitRepo.reflogEntry(0, message: 'before'),
      FakeGitRepo.reflogEntry(1, message: 'first'),
    ],
    sequenceResult: sequence ?? const MergeResult(state: MergeState.clean, conflicts: []),
    identity: identity ?? const GitIdentity(name: 'Ryko', email: 'ryko@example.com'),
  );

  Future<void> openMenu(WidgetTester tester, {int commit = 1}) => rightClick(tester, find.text('Commit $commit'));

  Future<void> pick(WidgetTester tester, String key) async {
    await tester.tap(find.text(g(key)).last);
    await base.settle(tester, 4);
  }

  group('commit context menu', () {
    testWidgets('commit context menu lists revert, cherry-pick, reset and copy hash', (tester) async {
      await pump(tester, repoWith());
      await openMenu(tester);
      for (final key in [
        'commit_revert',
        'commit_cherry_pick',
        'commit_reset_soft',
        'commit_reset_mixed',
        'commit_reset_hard',
        'commit_copy_hash',
      ]) {
        expect(find.text(g(key)), findsOneWidget, reason: key);
      }
    });

    testWidgets('revert runs on the right commit and says so', (tester) async {
      final repo = await pump(tester, repoWith());
      await openMenu(tester);
      await pick(tester, 'commit_revert');
      expect(repo.calls, contains('revert:${hash(1)}'));
      expect(find.text(g('reverted_ok')), findsOneWidget);
      await base.drainToasts(tester);
    });

    testWidgets('cherry-pick that is already applied says there was nothing to do', (tester) async {
      final repo = await pump(
        tester,
        repoWith(
          sequence: const MergeResult(state: MergeState.upToDate, conflicts: []),
        ),
      );
      await openMenu(tester);
      await pick(tester, 'commit_cherry_pick');
      expect(repo.calls, contains('cherry-pick:${hash(1)}'));
      expect(find.text(g('cherry_pick_nothing')), findsOneWidget);
      await base.drainToasts(tester);
    });

    testWidgets('a clean cherry-pick offers Undo as a cherry-pick', (tester) async {
      await pump(tester, repoWith());
      await openMenu(tester);
      await pick(tester, 'commit_cherry_pick');
      await tester.tap(find.byKey(const ValueKey('git-tab-changes')));
      await base.settle(tester, 4);
      expect(find.text(g('undo_action_cherry_pick')), findsOneWidget);
      await base.drainToasts(tester);
    });

    testWidgets('a cherry-pick conflict shows the banner naming the operation, and abort restores', (tester) async {
      final repo = await pump(
        tester,
        repoWith(
          sequence: const MergeResult(state: MergeState.conflicts, conflicts: ['scene.tscn']),
        ),
      );
      await openMenu(tester);
      await pick(tester, 'commit_cherry_pick');
      expect(find.text(g('cherry_pick_in_progress')), findsOneWidget);
      expect(find.text('scene.tscn'), findsWidgets);
      expect(find.text(g('merge_in_progress')), findsNothing);
      expect(find.byKey(const ValueKey('git-operation-continue')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('git-operation-abort')));
      await base.settle(tester, 4);
      expect(find.text(g('abort_confirm_title').toUpperCase()), findsOneWidget);
      expect(repo.calls, isNot(contains('operation-abort')), reason: 'nothing is aborted before the answer');
      await tester.tap(find.descendant(of: dialog, matching: find.text(g('abort_cherry_pick'))));
      await base.settle(tester, 4);
      expect(repo.calls, contains('operation-abort'));
      expect(find.text(g('cherry_pick_in_progress')), findsNothing);
      await base.drainToasts(tester);
    });

    testWidgets('a revert conflict names the revert and continue works once the conflicts are resolved', (tester) async {
      final repo = await pump(
        tester,
        repoWith(
          sequence: const MergeResult(state: MergeState.conflicts, conflicts: ['a.gd']),
        ),
      );
      await openMenu(tester);
      await pick(tester, 'commit_revert');
      expect(find.text(g('revert_in_progress')), findsOneWidget);
      repo.conflicts = const [];
      await tester.tap(find.text(g('i_resolved')));
      await base.settle(tester, 4);
      await tester.tap(find.byKey(const ValueKey('git-operation-continue')));
      await base.settle(tester, 4);
      expect(repo.calls, contains('operation-continue'));
      expect(find.text(g('revert_in_progress')), findsNothing);
      await base.drainToasts(tester);
    });

    testWidgets('the menu entries are disabled while an operation is half done', (tester) async {
      final repo = await pump(
        tester,
        repoWith(
          sequence: const MergeResult(state: MergeState.conflicts, conflicts: ['a.gd']),
        ),
      );
      await openMenu(tester);
      await pick(tester, 'commit_cherry_pick');
      repo.calls.clear();
      await openMenu(tester, commit: 0);
      await pick(tester, 'commit_revert');
      expect(repo.calls.where((c) => c.startsWith('revert')), isEmpty);
      await base.drainToasts(tester);
    });

    testWidgets('soft reset runs straight away and Undo is offered', (tester) async {
      final repo = await pump(tester, repoWith());
      await openMenu(tester);
      await pick(tester, 'commit_reset_soft');
      expect(dialog, findsNothing);
      expect(repo.calls, contains('reset:soft:${hash(1)}'));
      await tester.tap(find.byKey(const ValueKey('git-tab-changes')));
      await base.settle(tester, 4);
      expect(find.text(g('undo_action_reset')), findsOneWidget);
      await base.drainToasts(tester);
    });

    testWidgets('hard reset asks first and points at History of actions', (tester) async {
      final repo = await pump(tester, repoWith());
      await openMenu(tester);
      await pick(tester, 'commit_reset_hard');
      expect(dialog, findsOneWidget);
      expect(find.text(g('reset_hard_desc_history')), findsOneWidget);
      expect(find.textContaining(g('history_of_actions')), findsOneWidget);
      expect(repo.calls.where((c) => c.startsWith('reset')), isEmpty);
      await tester.tap(find.text(g('reset_hard_confirm')));
      await base.settle(tester, 4);
      expect(repo.calls, contains('reset:hard:${hash(1)}'));
      await base.drainToasts(tester);
    });

    testWidgets('cancelling the hard reset confirm does nothing', (tester) async {
      final repo = await pump(tester, repoWith());
      await openMenu(tester);
      await pick(tester, 'commit_reset_hard');
      await tester.tap(find.text(ghTr('cancel')));
      await base.settle(tester, 4);
      expect(repo.calls.where((c) => c.startsWith('reset')), isEmpty);
    });

    testWidgets('with no History of actions reachable the confirm says Restore appears right after', (tester) async {
      await pump(tester, repoWith(), undo: false, safe: false);
      await openMenu(tester);
      await pick(tester, 'commit_reset_hard');
      expect(find.text(g('reset_hard_desc_toast')), findsOneWidget);
      expect(find.textContaining(g('history_of_actions')), findsNothing);
    });

    testWidgets('with Undo on but Safe discard off the confirm points at the Restore toast, not the sheet', (tester) async {
      await pump(tester, repoWith(), undo: true, safe: false);
      await openMenu(tester);
      await pick(tester, 'commit_reset_hard');
      expect(find.text(g('reset_hard_desc_toast')), findsOneWidget);
      expect(find.textContaining(g('history_of_actions')), findsNothing);
    });

    testWidgets('with Safe discard on the saved work is listed in History of actions and restores from there', (tester) async {
      final repo = repoWith()
        ..resetSnapshotId = '1790000000'
        ..snapshots = const [DiscardSnapshot(id: '1790000000', label: 'Reset --hard to c100000', timestamp: 1790000000, fileCount: 1)];
      await pump(tester, repo, undo: false, safe: true);
      await openMenu(tester);
      await pick(tester, 'commit_reset_hard');
      expect(find.text(g('reset_hard_desc_history')), findsOneWidget);
      await tester.tap(find.text(g('reset_hard_confirm')));
      await base.settle(tester, 4);
      await base.drainToasts(tester);
      await tester.tap(find.byKey(const ValueKey('git-more-menu')));
      await base.settle(tester, 4);
      await tester.tap(find.text(g('history_of_actions')));
      await base.settle(tester, 4);
      await tester.tap(find.byKey(const ValueKey('git-snapshot-restore-1790000000')));
      await base.settle(tester, 4);
      expect(repo.calls, contains('restore:1790000000'));
      await base.drainToasts(tester);
    });

    testWidgets('a rebase in progress is named as a rebase and aborts through the operation abort', (tester) async {
      final repo = await pump(tester, FakeGitRepo(merging: true, conflicts: const ['a.gd'])..operation = OperationState.rebasing);
      expect(find.text(g('rebase_in_progress')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('git-operation-abort')));
      await base.settle(tester, 4);
      await tester.tap(find.descendant(of: dialog, matching: find.text(g('abort_rebase'))));
      await base.settle(tester, 4);
      expect(repo.calls, contains('operation-abort'));
      await base.drainToasts(tester);
    });

    testWidgets('a revert with nothing to undo says so instead of claiming a cherry-pick', (tester) async {
      await pump(
        tester,
        repoWith(
          sequence: const MergeResult(state: MergeState.upToDate, conflicts: []),
        ),
      );
      await openMenu(tester);
      await pick(tester, 'commit_revert');
      expect(find.text(g('revert_nothing')), findsOneWidget);
      expect(find.text(g('cherry_pick_nothing')), findsNothing);
      await base.drainToasts(tester);
    });

    testWidgets('a hard reset that saved work shows a Restore button that restores it', (tester) async {
      final repo = repoWith()..resetSnapshotId = '1790000000';
      await pump(tester, repo);
      await openMenu(tester);
      await pick(tester, 'commit_reset_hard');
      await tester.tap(find.text(g('reset_hard_confirm')));
      await base.settle(tester, 4);
      await tester.tap(find.text(g('restore_discarded')));
      await base.settle(tester, 4);
      expect(repo.calls, contains('restore:1790000000'));
      await base.drainToasts(tester);
    });

    testWidgets('copy hash puts the full hash on the clipboard', (tester) async {
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String?;
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
      await pump(tester, repoWith());
      await openMenu(tester);
      await pick(tester, 'commit_copy_hash');
      expect(copied, hash(1));
      await base.drainToasts(tester);
    });

    testWidgets('the menu and the dialogs do not overflow at 280 px, 1.3x text and RTL', (tester) async {
      await pump(tester, repoWith(), width: 280, scale: 1.3, direction: TextDirection.rtl);
      await openMenu(tester);
      await pick(tester, 'commit_reset_hard');
      expect(dialog, findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the banner does not overflow at 280 px, 1.3x text and RTL', (tester) async {
      await pump(
        tester,
        repoWith(
          sequence: const MergeResult(state: MergeState.conflicts, conflicts: ['a/very/long/path/to/some_scene_file.tscn']),
        ),
        width: 280,
        scale: 1.3,
        direction: TextDirection.rtl,
      );
      await openMenu(tester);
      await pick(tester, 'commit_cherry_pick');
      expect(find.byKey(const ValueKey('git-operation-abort')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await base.drainToasts(tester);
    });
  });

  group('ignore', () {
    const untracked = [GitChangedFile(path: 'build/out/app.tmp', status: '??'), GitChangedFile(path: 'main.gd', status: ' M')];

    Future<void> ignoreMenu(WidgetTester tester, String file) async {
      await rightClick(tester, find.text(file).first);
      await tester.tap(find.text(g('ignore_menu')));
      await base.settle(tester, 4);
    }

    setUp(() => GitSidebar.lastTab = GitTab.changes);

    testWidgets('an untracked file offers Ignore with file, folder and extension', (tester) async {
      await pump(tester, repoWith(files: untracked));
      await ignoreMenu(tester, 'build/out/app.tmp');
      expect(find.byKey(const ValueKey('git-ignore-kind-file')), findsOneWidget);
      expect(find.byKey(const ValueKey('git-ignore-kind-folder')), findsOneWidget);
      expect(find.byKey(const ValueKey('git-ignore-kind-extension')), findsOneWidget);
      expect(find.text('/build/out/app.tmp'), findsOneWidget);
      expect(find.text('/build/out/'), findsOneWidget);
      expect(find.text('*.tmp'), findsOneWidget);
    });

    testWidgets('a tracked file has no Ignore entry', (tester) async {
      await pump(tester, repoWith(files: untracked));
      await rightClick(tester, find.text('main.gd'));
      expect(find.text(g('ignore_menu')), findsNothing);
    });

    testWidgets('ignoring the extension writes *.tmp to the project once', (tester) async {
      final repo = await pump(tester, repoWith(files: untracked));
      await ignoreMenu(tester, 'build/out/app.tmp');
      await tester.tap(find.byKey(const ValueKey('git-ignore-kind-extension')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('git-ignore-confirm')));
      await base.settle(tester, 4);
      expect(repo.calls, contains('ignore:repo:*.tmp'));
      expect(find.text(g('ignore_added', {'pattern': '*.tmp'})), findsOneWidget);
      await base.drainToasts(tester);
      await ignoreMenu(tester, 'build/out/app.tmp');
      await tester.tap(find.byKey(const ValueKey('git-ignore-kind-extension')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('git-ignore-confirm')));
      await base.settle(tester, 4);
      expect(find.text(g('ignore_already', {'pattern': '*.tmp'})), findsOneWidget);
      await base.drainToasts(tester);
    });

    testWidgets('global scope drops the leading slash', (tester) async {
      final repo = await pump(tester, repoWith(files: untracked));
      await ignoreMenu(tester, 'build/out/app.tmp');
      await tester.tap(find.byKey(const ValueKey('git-ignore-scope-global')));
      await tester.pump();
      expect(find.text('app.tmp'), findsOneWidget);
      expect(find.text('out/'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('git-ignore-kind-folder')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('git-ignore-confirm')));
      await base.settle(tester, 4);
      expect(repo.calls, contains('ignore:global:out/'));
      await base.drainToasts(tester);
    });

    testWidgets('the dialog does not overflow at 280 px, 1.3x text and RTL', (tester) async {
      await pump(tester, repoWith(files: untracked), width: 280, scale: 1.3, direction: TextDirection.rtl);
      await ignoreMenu(tester, 'build/out/app.tmp');
      expect(find.byKey(const ValueKey('git-ignore-confirm')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    test('patterns escape what git would read as syntax and skip what does not exist', () {
      expect(gitIgnoreChoices('a/#note.txt', global: false).first.pattern, '/a/\\#note.txt');
      expect(gitIgnoreChoices('a/[x].txt', global: true).first.pattern, '\\[x\\].txt');
      expect(gitIgnoreChoices('Makefile', global: false).map((c) => c.kind), [GitIgnoreKind.file]);
      expect(gitIgnoreChoices('.env', global: false).map((c) => c.kind), [GitIgnoreKind.file]);
      expect(gitIgnoreChoices('dir/sub/', global: false), [(kind: GitIgnoreKind.folder, pattern: '/dir/sub/')]);
      expect(gitIgnoreChoices('dir/sub/', global: true), [(kind: GitIgnoreKind.folder, pattern: 'sub/')]);
      expect(gitIgnoreChoices('dir\\x.png', global: false).last.pattern, '*.png');
      expect(gitIgnoreChoices('', global: false), isEmpty);
    });
  });

  group('fix round 1', () {
    const none = GitIdentity(name: '', email: '');

    Future<void> confirmAbort(WidgetTester tester, String key) async {
      await tester.tap(find.byKey(const ValueKey('git-operation-abort')));
      await base.settle(tester, 4);
      await tester.tap(find.descendant(of: dialog, matching: find.text(g(key))));
      await base.settle(tester, 4);
    }

    testWidgets('cancelling the abort confirm leaves the operation alone', (tester) async {
      final repo = await pump(tester, FakeGitRepo(merging: true, conflicts: const ['a.gd']));
      await tester.tap(find.byKey(const ValueKey('git-operation-abort')));
      await base.settle(tester, 4);
      await tester.tap(find.descendant(of: dialog, matching: find.text(ghTr('cancel'))));
      await base.settle(tester, 4);
      expect(repo.calls, isNot(contains('abort-merge')));
      expect(find.text(g('merge_in_progress')), findsOneWidget);
    });

    testWidgets('the abort is chosen from the live state when the answer comes, not when the banner was built', (tester) async {
      final repo = await pump(tester, FakeGitRepo(merging: true, conflicts: const ['a.gd']));
      expect(find.text(g('merge_in_progress')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('git-operation-abort')));
      await base.settle(tester, 4);
      // While the dialog is open the merge turns into a rebase underneath the banner.
      repo.operation = OperationState.rebasing;
      await tester.tap(find.descendant(of: dialog, matching: find.text(g('abort_merge'))));
      await base.settle(tester, 4);
      expect(repo.calls, contains('operation-abort'));
      expect(repo.calls, isNot(contains('abort-merge')));
      await base.drainToasts(tester);
    });

    testWidgets('an abort that finds nothing in progress still clears the banner', (tester) async {
      final repo = await pump(
        tester,
        repoWith(
          sequence: const MergeResult(state: MergeState.conflicts, conflicts: ['a.gd']),
        ),
      );
      await openMenu(tester);
      await pick(tester, 'commit_cherry_pick');
      expect(find.text(g('cherry_pick_in_progress')), findsOneWidget);
      repo
        ..abortError = 'Nothing is in progress.'
        ..failureClearsOperation = true;
      await confirmAbort(tester, 'abort_cherry_pick');
      expect(find.text('Nothing is in progress.'), findsOneWidget, reason: 'the error is still shown');
      expect(find.text(g('cherry_pick_in_progress')), findsNothing, reason: 'the stale banner is gone');
      await base.drainToasts(tester);
    });

    testWidgets('Continue asks for an identity first and does not continue when it is declined', (tester) async {
      final repo = await pump(tester, FakeGitRepo(merging: true, identity: none)..operation = OperationState.cherryPicking);
      expect(find.text(g('cherry_pick_in_progress')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('git-operation-continue')));
      await base.settle(tester, 4);
      expect(find.text(g('identity_prompt_desc')), findsOneWidget);
      expect(repo.calls, isNot(contains('operation-continue')));
      await tester.tap(find.text(ghTr('cancel')));
      await base.settle(tester, 4);
      expect(repo.calls, isNot(contains('operation-continue')));
      expect(find.text(g('cherry_pick_in_progress')), findsOneWidget);
    });

    testWidgets('a continue that fails keeps the banner and shows the reason', (tester) async {
      final repo = await pump(
        tester,
        repoWith(
          sequence: const MergeResult(state: MergeState.conflicts, conflicts: ['a.gd']),
        ),
      );
      await openMenu(tester);
      await pick(tester, 'commit_cherry_pick');
      repo.conflicts = const [];
      await tester.tap(find.text(g('i_resolved')));
      await base.settle(tester, 4);
      repo.continueError = 'The cherry-pick could not finish: hook said no';
      await tester.tap(find.byKey(const ValueKey('git-operation-continue')));
      await base.settle(tester, 4);
      expect(find.textContaining('hook said no'), findsOneWidget);
      expect(find.text(g('cherry_pick_in_progress')), findsOneWidget, reason: 'the resolved work is still in progress');
      await base.drainToasts(tester);
    });

    for (final mode in ['soft', 'mixed']) {
      testWidgets('a $mode reset to a commit that is not on this branch confirms first', (tester) async {
        final repo = repoWith()..notAncestors.add(hash(1));
        await pump(tester, repo);
        await openMenu(tester);
        await pick(tester, 'commit_reset_$mode');
        expect(repo.calls, contains('is-ancestor:${hash(1)}'));
        expect(dialog, findsOneWidget);
        expect(find.textContaining('git reflog'), findsOneWidget, reason: 'says where to find the left-behind commits');
        expect(repo.calls.where((c) => c.startsWith('reset')), isEmpty);
        await tester.tap(find.text(g('reset_anyway_confirm')));
        await base.settle(tester, 4);
        expect(repo.calls, contains('reset:$mode:${hash(1)}'));
        await base.drainToasts(tester);
      });
    }

    testWidgets('a hard reset to a commit that is not on this branch shows both warnings in one dialog', (tester) async {
      final repo = repoWith()..notAncestors.add(hash(1));
      await pump(tester, repo);
      await openMenu(tester);
      await pick(tester, 'commit_reset_hard');
      expect(dialog, findsOneWidget);
      expect(find.textContaining(g('reset_hard_desc_history')), findsOneWidget);
      expect(find.textContaining('git reflog'), findsOneWidget);
      await tester.tap(find.text(g('reset_hard_confirm')));
      await base.settle(tester, 4);
      expect(repo.calls, contains('reset:hard:${hash(1)}'));
      await base.drainToasts(tester);
    });

    testWidgets('a soft reset to an ancestor still runs without a dialog', (tester) async {
      final repo = await pump(tester, repoWith());
      await openMenu(tester);
      await pick(tester, 'commit_reset_soft');
      expect(dialog, findsNothing);
      expect(repo.calls, contains('reset:soft:${hash(1)}'));
      await base.drainToasts(tester);
    });

    for (final key in ['commit_revert', 'commit_cherry_pick']) {
      testWidgets('$key asks for an identity first and does not run when it is declined', (tester) async {
        final repo = repoWith(identity: none);
        await pump(tester, repo);
        await openMenu(tester);
        await pick(tester, key);
        expect(find.text(g('identity_prompt_desc')), findsOneWidget);
        expect(repo.calls.where((c) => c.startsWith('revert') || c.startsWith('cherry-pick')), isEmpty);
        await tester.tap(find.text(ghTr('cancel')));
        await base.settle(tester, 4);
        expect(repo.calls.where((c) => c.startsWith('revert') || c.startsWith('cherry-pick')), isEmpty);
      });
    }

    testWidgets('revert goes ahead once the identity is saved from the prompt', (tester) async {
      final repo = repoWith(identity: none);
      await pump(tester, repo);
      await openMenu(tester);
      await pick(tester, 'commit_revert');
      await tester.enterText(
        find.descendant(of: find.byKey(const ValueKey('git-identity-name')), matching: find.byType(TextField)),
        'Ryko',
      );
      await tester.enterText(
        find.descendant(of: find.byKey(const ValueKey('git-identity-email')), matching: find.byType(TextField)),
        'ryko@example.com',
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('git-identity-save')));
      await base.settle(tester, 4);
      expect(repo.calls, containsAllInOrder(['identity-set:global:Ryko:ryko@example.com', 'revert:${hash(1)}']));
      await base.drainToasts(tester);
    });
  });

  group('identity', () {
    setUp(() => GitSidebar.lastTab = GitTab.changes);
    const dirty = [GitChangedFile(path: 'a.gd', status: ' M')];
    const none = GitIdentity(name: '', email: '');

    Future<void> ctrlEnter(WidgetTester tester) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    }

    Finder messageField() => find.descendant(of: find.byKey(const ValueKey('git-commit-message')), matching: find.byType(TextField));

    testWidgets('the commit bar shows the author line', (tester) async {
      await pump(tester, repoWith(files: dirty));
      expect(find.text(g('commit_as', {'name': 'Ryko'})), findsOneWidget);
    });

    testWidgets('missing identity prompts before the first commit and the commit then goes ahead', (tester) async {
      final repo = await pump(tester, repoWith(files: dirty, identity: none));
      expect(find.text(g('identity_set_prompt')), findsOneWidget);
      await tester.enterText(messageField(), 'First');
      await ctrlEnter(tester);
      await base.settle(tester, 4);
      expect(find.text(g('identity_prompt_desc')), findsOneWidget);
      expect(repo.calls.where((c) => c.startsWith('commit')), isEmpty);
      await tester.enterText(
        find.descendant(of: find.byKey(const ValueKey('git-identity-name')), matching: find.byType(TextField)),
        'Ryko',
      );
      await tester.enterText(
        find.descendant(of: find.byKey(const ValueKey('git-identity-email')), matching: find.byType(TextField)),
        'ryko@example.com',
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('git-identity-save')));
      await base.settle(tester, 4);
      expect(repo.calls, containsAllInOrder(['identity-set:global:Ryko:ryko@example.com', 'stage:.', 'commit:First']));
      await base.drainToasts(tester);
    });

    testWidgets('an identity set outside the app does not trigger the prompt', (tester) async {
      final repo = await pump(tester, repoWith(files: dirty, identity: none));
      expect(find.text(g('identity_set_prompt')), findsOneWidget);
      repo.identity = const GitIdentity(name: 'Ryko', email: 'ryko@example.com');
      await tester.enterText(messageField(), 'First');
      await ctrlEnter(tester);
      await base.settle(tester, 4);
      expect(find.text(g('identity_prompt_desc')), findsNothing);
      expect(repo.calls, containsAllInOrder(['stage:.', 'commit:First']));
      await base.drainToasts(tester);
    });

    testWidgets('cancelling the identity prompt does not commit', (tester) async {
      final repo = await pump(tester, repoWith(files: dirty, identity: none));
      await tester.enterText(messageField(), 'First');
      await ctrlEnter(tester);
      await base.settle(tester, 4);
      await tester.tap(find.text(ghTr('cancel')));
      await base.settle(tester, 4);
      expect(repo.calls.where((c) => c.startsWith('commit')), isEmpty);
    });

    testWidgets('the identity can be saved for this repository only', (tester) async {
      final repo = await pump(tester, repoWith(files: dirty));
      await tester.tap(find.byKey(const ValueKey('git-author-line')));
      await base.settle(tester, 4);
      await tester.tap(find.byKey(const ValueKey('git-identity-scope-repo')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('git-identity-save')));
      await base.settle(tester, 4);
      expect(repo.calls, contains('identity-set:repo:Ryko:ryko@example.com'));
      await base.drainToasts(tester);
    });

    testWidgets('a refused identity shows the reason inside the form', (tester) async {
      final repo = await pump(tester, repoWith(files: dirty));
      rust.on('crateApiGitGitIdentitySet', ({
        required String path,
        required IdentityScope scope,
        required String name,
        required String email,
      }) async {
        repo.calls.add('identity-refused');
        throw 'Enter a valid email address.';
      });
      await tester.tap(find.byKey(const ValueKey('git-author-line')));
      await base.settle(tester, 4);
      await tester.tap(find.byKey(const ValueKey('git-identity-save')));
      await base.settle(tester, 4);
      expect(find.byKey(const ValueKey('git-identity-error')), findsOneWidget);
      expect(find.text('Enter a valid email address.'), findsOneWidget);
    });

    testWidgets('the commit bar, author line and identity modal do not overflow at 280 px, 1.3x text and RTL', (tester) async {
      await pump(
        tester,
        repoWith(
          files: dirty,
          identity: const GitIdentity(name: 'A Very Long Name Indeed Of Someone', email: 'long.address@example.org'),
        ),
        width: 280,
        scale: 1.3,
        direction: TextDirection.rtl,
      );
      expect(tester.takeException(), isNull);
      await tester.tap(find.byKey(const ValueKey('git-author-line')));
      await base.settle(tester, 4);
      expect(find.byKey(const ValueKey('git-identity-save')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
