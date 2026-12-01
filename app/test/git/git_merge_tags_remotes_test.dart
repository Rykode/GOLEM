import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:godothub/git/git_branches_tab.dart';
import 'package:godothub/git/git_controller.dart';
import 'package:godothub/git/git_remotes_modal.dart';
import 'package:godothub/git/git_sidebar.dart';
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
const branches = [
  GitBranchInfo(name: 'main', isCurrent: true, hasUpstream: true),
  GitBranchInfo(name: 'feature', isCurrent: false, hasUpstream: false),
];

String g(String key, [Map<String, Object?> args = const {}]) => ghTr('git:$key', args: args);

GitLogEntry entryCommit(int i) => GitLogEntry(
  hash: 'c$i'.padRight(40, '0'),
  parents: [if (i > 0) 'c${i - 1}'.padRight(40, '0')],
  message: 'Commit $i',
  author: 'Ryko',
  date: '2026-11-0${i % 9 + 1}',
);

TagInfo tag(String name, {String message = '', int at = 1790000000}) =>
    TagInfo(name: name, target: 'abc1234'.padRight(40, '0'), annotated: message.isNotEmpty, message: message, timestamp: at);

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

Finder inTab(Finder f) => find.descendant(of: find.byType(GitBranchesTab), matching: f);

Finder get dialog => find.byType(GhConfirmDialog);

void main() {
  late FakeRustApi rust;
  TestGesture? mouse;
  setUpAll(() async {
    await base.loadFont('Inter', ['assets/fonts/inter-latin.ttf']);
    await base.loadFont('MapleMono', ['assets/fonts/maple-mono-nf-400.ttf', 'assets/fonts/maple-mono-nf-500.ttf']);
  });
  setUp(setUpTestI18n);
  setUp(() {
    rust = installFakeRust();
    base.rust = rust;
    UiPrefsStore.instance = UiPrefsStore(MemoryUiPrefsBackend());
    GitSidebar.lastTab = GitTab.branches;
    mouse = null;
  });

  Future<FakeGitRepo> pump(
    WidgetTester tester,
    FakeGitRepo repo, {
    bool undo = false,
    double width = 360,
    double scale = 1,
    TextDirection direction = TextDirection.ltr,
  }) async {
    repo.install(rust);
    await tester.pumpWidget(const SizedBox());
    await base.pumpHost(
      tester,
      settings: copySettings(baseSettings, setupComplete: true, gitUndo: undo, gitSafeDiscard: false),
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

  Future<void> hover(WidgetTester tester, Finder target) async {
    var gesture = mouse;
    if (gesture == null) {
      gesture = mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await gesture.addPointer(location: Offset.zero);
      addTearDown(gesture.removePointer);
    }
    await tester.pump();
    await gesture.moveTo(tester.getCenter(target));
    await tester.pump(const Duration(milliseconds: 300));
  }

  FakeGitRepo repoWith({MergeResult? result, List<TagInfo> tags = const [], List<GitRemoteInfo> remotes = origin}) => FakeGitRepo(
    branches: branches,
    remotes: remotes,
    commits: [entryCommit(1), entryCommit(0)],
    tags: tags,
    mergeResult: result ?? const MergeResult(state: MergeState.clean, conflicts: []),
    reflog: [
      FakeGitRepo.reflogEntry(0, message: 'before'),
      FakeGitRepo.reflogEntry(1, message: 'first'),
    ],
  );

  Future<void> mergeFeature(WidgetTester tester, {MergeStrategy? pick}) async {
    await rightClick(tester, inTab(find.text('feature')));
    await tester.tap(find.text(g('merge_into_current')).last);
    await base.settle(tester, 4);
    if (pick != null) {
      await tester.tap(find.byKey(ValueKey('git-merge-strategy-${pick.name}')));
      await tester.pump();
    }
    await tester.tap(find.byKey(const ValueKey('git-merge-confirm')));
    await base.settle(tester);
  }

  group('merge', () {
    testWidgets("branch row menu offers 'Merge into current' and merges fast-forward by default", (tester) async {
      final repo = await pump(tester, repoWith());
      await rightClick(tester, inTab(find.text('feature')));
      expect(find.text(g('merge_into_current')), findsOneWidget);
      await tester.tap(find.text(g('merge_into_current')));
      await base.settle(tester, 4);
      expect(find.text(g('merge_strategy_ff')), findsOneWidget);
      expect(find.text(g('merge_strategy_no_ff')), findsOneWidget);
      expect(find.text(g('merge_strategy_squash')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('git-merge-confirm')));
      await base.settle(tester);
      expect(repo.calls, contains('merge:feature:ff'));
      expect(find.text(g('merged_ok', {'branch': 'feature'})), findsOneWidget);
      await base.drainToasts(tester);
    });

    testWidgets('the hover action opens the same picker and the chosen strategy is used', (tester) async {
      final repo = await pump(tester, repoWith());
      await hover(tester, inTab(find.text('feature')));
      await tester.tap(find.bySemanticsLabel(g('merge_into_current')).first);
      await base.settle(tester, 4);
      await tester.tap(find.byKey(const ValueKey('git-merge-strategy-noFf')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('git-merge-confirm')));
      await base.settle(tester);
      expect(repo.calls, contains('merge:feature:noFf'));
      await base.drainToasts(tester);
    });

    testWidgets('cancelling the picker merges nothing', (tester) async {
      final repo = await pump(tester, repoWith());
      await rightClick(tester, inTab(find.text('feature')));
      await tester.tap(find.text(g('merge_into_current')));
      await base.settle(tester, 4);
      await tester.tap(find.text(ghTr('cancel')));
      await base.settle(tester, 4);
      expect(repo.calls.where((c) => c.startsWith('merge:')), isEmpty);
    });

    testWidgets('the current branch has no merge entry', (tester) async {
      await pump(tester, repoWith());
      await rightClick(tester, inTab(find.text('main')));
      expect(find.text(g('merge_into_current')), findsNothing);
    });

    testWidgets('merge conflict state shows the phase 1 merge banner', (tester) async {
      final repo = await pump(
        tester,
        repoWith(
          result: const MergeResult(state: MergeState.conflicts, conflicts: ['scene.tscn']),
        ),
      );
      expect(find.text(g('merge_in_progress')), findsNothing);
      await mergeFeature(tester);
      expect(repo.calls, contains('merge:feature:ff'));
      expect(find.text(g('merge_in_progress')), findsOneWidget);
      expect(find.text('scene.tscn'), findsWidgets);
      expect(find.text(g('abort_merge')), findsOneWidget);
      await rightClick(tester, inTab(find.text('feature')));
      expect(find.text(g('merge_into_current')), findsNothing, reason: 'no second merge while one is open');
      await base.drainToasts(tester);
    });

    testWidgets('up to date says so and a squash says the changes are staged', (tester) async {
      await pump(
        tester,
        repoWith(
          result: const MergeResult(state: MergeState.upToDate, conflicts: []),
        ),
      );
      await mergeFeature(tester);
      expect(find.text(g('merge_up_to_date')), findsOneWidget);
      await base.drainToasts(tester);
    });

    testWidgets('a squash reports staged changes, and a conflicting squash reports a rollback without the banner', (tester) async {
      final repo = await pump(tester, repoWith());
      await mergeFeature(tester, pick: MergeStrategy.squash);
      expect(repo.calls, contains('merge:feature:squash'));
      expect(find.text(g('merge_squash_staged', {'branch': 'feature'})), findsOneWidget);
      await base.drainToasts(tester);
      repo.mergeResult = const MergeResult(state: MergeState.conflicts, conflicts: ['a.gd', 'b.gd']);
      await mergeFeature(tester, pick: MergeStrategy.squash);
      expect(find.textContaining('2'), findsWidgets);
      expect(find.text(g('merge_in_progress')), findsNothing);
      await base.drainToasts(tester);
    });

    testWidgets('a failed merge shows the git message and changes nothing in the sidebar', (tester) async {
      final repo = await pump(tester, repoWith());
      rust.on('crateApiGitGitMerge', ({required String path, required String branch, required MergeStrategy strategy}) async {
        repo.calls.add('merge-refused');
        throw 'The merge could not start: local changes would be overwritten';
      });
      await mergeFeature(tester);
      expect(find.textContaining('could not start'), findsOneWidget);
      expect(find.text(g('merge_in_progress')), findsNothing);
      await base.drainToasts(tester);
    });

    testWidgets('a clean merge offers Undo when Undo is on', (tester) async {
      await pump(tester, repoWith(), undo: true);
      await mergeFeature(tester);
      await tester.tap(find.byKey(const ValueKey('git-tab-changes')));
      await base.settle(tester, 4);
      expect(find.byKey(const ValueKey('git-undo-bar')), findsOneWidget);
      expect(find.text(g('undo_action_merge')), findsOneWidget);
      await base.drainToasts(tester);
    });

    testWidgets('the picker does not overflow at 280 px, 1.3x text and RTL', (tester) async {
      await pump(tester, repoWith(), width: 280, scale: 1.3, direction: TextDirection.rtl);
      await rightClick(tester, inTab(find.text('feature')));
      await tester.tap(find.text(g('merge_into_current')));
      await base.settle(tester, 4);
      expect(find.byKey(const ValueKey('git-merge-confirm')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('a merge that stops without conflicts says so instead of reporting conflicts', (tester) async {
    final repo = await pump(
      tester,
      repoWith(
        result: const MergeResult(state: MergeState.stopped, conflicts: []),
      ),
    );
    await mergeFeature(tester);
    expect(repo.calls, contains('merge:feature:ff'));
    expect(find.text(g('merge_stopped')), findsOneWidget);
    expect(find.textContaining('0 file'), findsNothing);
    await base.drainToasts(tester);
  });

  testWidgets('a merge asks for an identity first and does not run when it is declined', (tester) async {
    final repo = repoWith()..identity = const GitIdentity(name: '', email: '');
    await pump(tester, repo);
    await rightClick(tester, inTab(find.text('feature')));
    await tester.tap(find.text(g('merge_into_current')).last);
    await base.settle(tester, 4);
    await tester.tap(find.byKey(const ValueKey('git-merge-confirm')));
    await base.settle(tester, 4);
    expect(find.text(g('identity_prompt_desc')), findsOneWidget);
    expect(repo.calls.where((c) => c.startsWith('merge:')), isEmpty);
    await tester.tap(find.text(ghTr('cancel')));
    await base.settle(tester, 4);
    expect(repo.calls.where((c) => c.startsWith('merge:')), isEmpty);
  });

  testWidgets('a squash merge does not ask for an identity because it only stages', (tester) async {
    final repo = repoWith()..identity = const GitIdentity(name: '', email: '');
    await pump(tester, repo);
    await mergeFeature(tester, pick: MergeStrategy.squash);
    expect(find.text(g('identity_prompt_desc')), findsNothing);
    expect(repo.calls, contains('merge:feature:squash'));
    await base.drainToasts(tester);
  });

  group('tags', () {
    Finder row(String name) => find.byKey(ValueKey('git-tag-$name'));

    testWidgets('tags section lists tags newest first and pushes one', (tester) async {
      final repo = await pump(
        tester,
        repoWith(
          tags: [
            tag('v2', message: 'Second release', at: 1790000100),
            tag('v1'),
          ],
        ),
      );
      expect(inTab(find.text(g('tags_title'))), findsOneWidget);
      expect(tester.getTopLeft(row('v2')).dy, lessThan(tester.getTopLeft(row('v1')).dy));
      expect(find.text('Second release'), findsOneWidget);
      expect(find.text(g('tag_annotated')), findsOneWidget);
      await hover(tester, row('v1'));
      await tester.tap(find.descendant(of: row('v1'), matching: find.bySemanticsLabel(g('push_tag'))));
      await base.settle(tester);
      expect(repo.calls, contains('tag-push:origin:v1'));
      expect(find.text(g('tag_pushed', {'remote': 'origin'})), findsOneWidget, reason: 'the toast names the remote');
      await base.drainToasts(tester);
    });

    testWidgets('deleting a lightweight tag asks first, and cancelling deletes nothing', (tester) async {
      final repo = await pump(tester, repoWith(tags: [tag('v1')]));
      await hover(tester, row('v1'));
      await tester.tap(find.descendant(of: row('v1'), matching: find.bySemanticsLabel(g('delete_tag'))));
      await base.settle(tester, 4);
      expect(dialog, findsOneWidget);
      expect(find.text(g('delete_tag_desc')), findsOneWidget);
      await tester.tap(find.descendant(of: dialog, matching: find.text(ghTr('cancel'))));
      await base.settle(tester, 4);
      expect(repo.calls.where((c) => c.startsWith('tag-delete')), isEmpty);
      await hover(tester, row('v1'));
      await tester.tap(find.descendant(of: row('v1'), matching: find.bySemanticsLabel(g('delete_tag'))));
      await base.settle(tester, 4);
      await tester.tap(find.descendant(of: dialog, matching: find.text(g('delete_tag'))));
      await base.settle(tester);
      expect(repo.calls, contains('tag-delete:v1'));
      expect(row('v1'), findsNothing);
      await base.drainToasts(tester);
    });

    testWidgets('deleting an annotated tag says its message is lost with it', (tester) async {
      final repo = await pump(tester, repoWith(tags: [tag('v2', message: 'Second release\nwith notes')]));
      await hover(tester, row('v2'));
      await tester.tap(find.descendant(of: row('v2'), matching: find.bySemanticsLabel(g('delete_tag'))));
      await base.settle(tester, 4);
      expect(dialog, findsOneWidget);
      expect(find.textContaining('Second release'), findsWidgets);
      expect(find.text(g('delete_tag_desc_annotated', {'message': 'Second release'})), findsOneWidget);
      await tester.tap(find.descendant(of: dialog, matching: find.text(g('delete_tag'))));
      await base.settle(tester);
      expect(repo.calls, contains('tag-delete:v2'));
      await base.drainToasts(tester);
    });

    testWidgets('deleting a remote tag asks first and can be cancelled', (tester) async {
      final repo = await pump(tester, repoWith(tags: [tag('v1')]));
      await hover(tester, row('v1'));
      await tester.tap(find.descendant(of: row('v1'), matching: find.bySemanticsLabel(g('delete_remote_tag'))));
      await base.settle(tester, 4);
      expect(dialog, findsOneWidget);
      expect(find.descendant(of: dialog, matching: find.textContaining('V1 FROM ORIGIN')), findsOneWidget);
      await tester.tap(find.descendant(of: dialog, matching: find.text(ghTr('cancel'))));
      await base.settle(tester, 4);
      expect(repo.calls.where((c) => c.startsWith('tag-delete-remote')), isEmpty);
      await hover(tester, row('v1'));
      await tester.tap(find.descendant(of: row('v1'), matching: find.bySemanticsLabel(g('delete_remote_tag'))));
      await base.settle(tester, 4);
      await tester.tap(find.descendant(of: dialog, matching: find.text(g('delete_remote_tag'))));
      await base.settle(tester);
      expect(repo.calls, contains('tag-delete-remote:origin:v1'));
      expect(find.text(g('tag_remote_deleted', {'remote': 'origin'})), findsOneWidget);
      await base.drainToasts(tester);
    });

    testWidgets('a tag can be created with a message and a duplicate name shows the error', (tester) async {
      final repo = await pump(tester, repoWith(tags: [tag('v1')]));
      await tester.tap(find.byKey(const ValueKey('git-tag-new')));
      await base.settle(tester, 4);
      final fields = find.descendant(of: find.byType(GitBranchesTab), matching: find.byType(TextField));
      final name = fields.at(1);
      await tester.enterText(name, 'v2');
      await tester.enterText(fields.at(2), 'Ship it');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('git-tag-create')));
      await base.settle(tester);
      expect(repo.calls, contains('tag:v2:Ship it'));
      expect(row('v2'), findsOneWidget);
      await base.drainToasts(tester);
      await tester.tap(find.byKey(const ValueKey('git-tag-new')));
      await base.settle(tester, 4);
      await tester.enterText(fields.at(1), 'v2');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('git-tag-create')));
      await base.settle(tester);
      expect(find.textContaining('already exists'), findsOneWidget);
      await base.drainToasts(tester);
    });

    testWidgets('a repository with no commits can not be tagged', (tester) async {
      await pump(tester, FakeGitRepo(branches: branches, remotes: origin));
      expect(find.text(g('tag_no_commits')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('git-tag-new')), warnIfMissed: false);
      await tester.pump();
      expect(find.byKey(const ValueKey('git-tag-create')), findsNothing);
    });

    testWidgets('push is unavailable without a remote', (tester) async {
      final repo = await pump(tester, repoWith(tags: [tag('v1')], remotes: const []));
      await hover(tester, row('v1'));
      await tester.tap(find.descendant(of: row('v1'), matching: find.bySemanticsLabel(g('push_tag'))), warnIfMissed: false);
      await base.settle(tester, 4);
      expect(repo.calls.where((c) => c.startsWith('tag-push')), isEmpty);
    });

    testWidgets('the tags section does not overflow at 280 px, 1.3x text and RTL', (tester) async {
      await pump(
        tester,
        repoWith(
          tags: [
            tag('release/2026.12.01-a-really-long-tag-name', message: 'A long annotated message that should truncate, not overflow'),
            tag('v1'),
          ],
        ),
        width: 280,
        scale: 1.3,
        direction: TextDirection.rtl,
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('remotes modal', () {
    testWidgets('the modal reloads the remotes of the new project when the project changes', (tester) async {
      final second = Project(
        id: 'p2',
        name: 'Other',
        path: 'C:/games/other',
        godotVersion: '4.3',
        createdAt: '2026-01-01T00:00:00Z',
        pinned: false,
        sortOrder: 0,
        launchArguments: '',
        tags: const [],
        totalTimeSeconds: BigInt.zero,
        timeTodaySeconds: BigInt.zero,
        timeWeekSeconds: BigInt.zero,
        missing: false,
      );
      repoWith().install(rust);
      rust.on('crateApiGitGitRemoteDetails', ({required String path}) async {
        final other = path.contains('other');
        return [
          RemoteDetail(
            name: other ? 'second' : 'origin',
            url: other ? 'https://example.com/second.git' : 'https://example.com/first.git',
            pushUrl: '',
          ),
        ];
      });
      final controller = GitRepoController(project: base.demo, gitStatus: null);
      addTearDown(controller.dispose);
      await tester.pumpWidget(const SizedBox());
      await base.pumpHost(
        tester,
        body: GitRemotesModal(controller: controller, onClose: () {}),
      );
      await base.settle(tester);
      expect(find.byKey(const ValueKey('git-remote-origin|https://example.com/first.git')), findsOneWidget);
      controller.switchProject(second, null);
      await base.settle(tester);
      expect(find.byKey(const ValueKey('git-remote-origin|https://example.com/first.git')), findsNothing);
      expect(find.byKey(const ValueKey('git-remote-second|https://example.com/second.git')), findsOneWidget);
    });

    Future<void> openModal(WidgetTester tester) async {
      await tester.tap(find.byKey(const ValueKey('git-more-menu')));
      await base.settle(tester, 4);
      await tester.tap(find.text(g('manage_remotes')));
      await base.settle(tester, 4);
    }

    Finder remoteRow(String name, String url) => find.byKey(ValueKey('git-remote-$name|$url'));

    Finder fieldIn(Finder row, int i) => find.descendant(of: row, matching: find.byType(TextField)).at(i);

    const originUrl = 'https://example.invalid/origin.git';

    testWidgets('remotes modal edits and removes a remote', (tester) async {
      final repo = await pump(tester, repoWith());
      await openModal(tester);
      final row = remoteRow('origin', originUrl);
      expect(row, findsOneWidget);
      expect(find.byKey(const ValueKey('git-remote-save-origin')).evaluate().isNotEmpty, isTrue);
      await tester.enterText(fieldIn(row, 1), 'https://example.com/new.git');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('git-remote-save-origin')));
      await base.settle(tester);
      expect(repo.calls, contains('remote-url:origin:https://example.com/new.git'));
      final updated = remoteRow('origin', 'https://example.com/new.git');
      expect(updated, findsOneWidget);
      await tester.enterText(fieldIn(updated, 0), 'upstream');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('git-remote-save-origin')));
      await base.settle(tester);
      expect(repo.calls, contains('remote-rename:origin:upstream'));
      await tester.tap(find.byKey(const ValueKey('git-remote-remove-upstream')));
      await base.settle(tester, 4);
      expect(dialog, findsOneWidget);
      await tester.tap(find.descendant(of: dialog, matching: find.text(g('remote_remove'))));
      await base.settle(tester);
      expect(repo.calls, contains('remote-remove:upstream'));
      expect(find.text(g('remotes_empty')), findsOneWidget);
      await base.drainToasts(tester);
    });

    testWidgets('a refused URL after a rename puts the old name back', (tester) async {
      final repo = await pump(tester, repoWith());
      await openModal(tester);
      rust.on('crateApiGitGitRemoteSetUrl', ({required String path, required String name, required String url}) async {
        repo.calls.add('remote-url-refused:$name');
        throw 'That is not a valid remote URL.';
      });
      final row = remoteRow('origin', originUrl);
      await tester.enterText(fieldIn(row, 0), 'upstream');
      await tester.enterText(fieldIn(row, 1), 'https://example.com/new.git');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('git-remote-save-origin')));
      await base.settle(tester);
      expect(
        repo.calls,
        containsAllInOrder(['remote-rename:origin:upstream', 'remote-url-refused:upstream', 'remote-rename:upstream:origin']),
      );
      expect(find.textContaining('not a valid remote URL'), findsOneWidget);
      expect(remoteRow('origin', originUrl), findsOneWidget, reason: 'the list shows the original name again');
      await base.drainToasts(tester);
    });

    testWidgets('removing a remote can be cancelled', (tester) async {
      final repo = await pump(tester, repoWith());
      await openModal(tester);
      await tester.tap(find.byKey(const ValueKey('git-remote-remove-origin')));
      await base.settle(tester, 4);
      await tester.tap(find.descendant(of: dialog, matching: find.text(ghTr('cancel'))));
      await base.settle(tester, 4);
      expect(repo.calls.where((c) => c.startsWith('remote-remove')), isEmpty);
      expect(remoteRow('origin', originUrl), findsOneWidget);
    });

    testWidgets('adding a remote works and a duplicate name shows the refusal', (tester) async {
      final repo = await pump(tester, repoWith());
      await openModal(tester);
      final fields = find.descendant(of: find.byType(GitRemotesModal), matching: find.byType(TextField));
      final count = fields.evaluate().length;
      await tester.enterText(fields.at(count - 2), 'backup');
      await tester.enterText(fields.at(count - 1), 'https://example.com/backup.git');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('git-remote-add')));
      await base.settle(tester);
      expect(repo.calls, contains('remote-add:backup:https://example.com/backup.git'));
      expect(remoteRow('backup', 'https://example.com/backup.git'), findsOneWidget);
      final again = find.descendant(of: find.byType(GitRemotesModal), matching: find.byType(TextField));
      final n = again.evaluate().length;
      await tester.enterText(again.at(n - 2), 'backup');
      await tester.enterText(again.at(n - 1), 'https://example.com/other.git');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('git-remote-add')));
      await base.settle(tester);
      expect(find.byKey(const ValueKey('git-remote-error')), findsOneWidget);
      expect(find.textContaining('already exists'), findsOneWidget);
      await base.drainToasts(tester);
    });
  });
}
