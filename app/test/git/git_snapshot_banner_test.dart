import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:godothub/git/git_sidebar.dart';
import 'package:godothub/git/git_snapshot_banner.dart';
import 'package:godothub/logic/settings_copy.dart';
import 'package:godothub/projects/project_card.dart';
import 'package:godothub/src/rust/api/types.dart';
import 'package:godothub/src/ui_prefs.dart';
import 'package:godothub/ui/controls/checkbox.dart';
import 'package:godothub/ui/core/i18n.dart';
import 'package:godothub/ui/feedback/toast.dart';

import '../projects/project_actions_test.dart' as base;
import '../projects/projects_view_test.dart' as view;
import '../support/fake_git.dart';
import '../support/fake_rust.dart';
import '../titlebar_test.dart' show baseSettings;
import '../ui/i18n_setup.dart';

String g(String key) => ghTr('git:$key');

void main() {
  late FakeRustApi rust;
  late List<String> recorded;
  setUpAll(() async {
    await base.loadFont('Inter', ['assets/fonts/inter-latin.ttf']);
    await base.loadFont('MapleMono', ['assets/fonts/maple-mono-nf-400.ttf', 'assets/fonts/maple-mono-nf-500.ttf']);
  });
  setUp(setUpTestI18n);
  setUp(() {
    rust = installFakeRust();
    base.rust = rust;
    view.rust = rust;
    view.prefs = UiPrefsStore(MemoryUiPrefsBackend());
    UiPrefsStore.instance = view.prefs;
    gitClearPendingSnapshots();
    recorded = [];
  });

  /// A projects list with one project on Godot 4.3. [repo] answers the git calls; [isRepo] is what the status says.
  Future<FakeGitRepo> pumpView(WidgetTester tester, {bool on = true, bool isRepo = true, FakeGitRepo? repo}) async {
    final fake = repo ?? FakeGitRepo();
    view.backend([view.project('a', 'Alpha')]);
    fake.install(rust);
    rust
      ..on(
        'crateApiGitBatchGitStatus',
        ({required List<String> paths}) async => {
          for (final path in paths) path: GitStatus(branch: 'main', hasUncommitted: false, isRepo: isRepo),
        },
      )
      ..on('crateApiProjectsUpdateProject', ({required String id, required ProjectUpdate updates}) async {
        recorded.add(updates.godotVersion ?? '');
        return view.store.first;
      });
    await view.pumpView(tester, copySettings(view.viewSettings(), gitVersionSnapshot: on));
    return fake;
  }

  Future<void> changeVersion(WidgetTester tester, String tag) async {
    tester.widget<ProjectCard>(find.byType(ProjectCard)).callbacks.onVersionChange(tag);
    await view.settle(tester, 5);
  }

  Future<void> confirm(WidgetTester tester) async {
    await tester.tap(find.text(g('snapshot_dialog_confirm')));
    await view.settle(tester, 5);
  }

  group('version change', () {
    testWidgets('offers a snapshot first, on by default, and the change waits for the answer', (tester) async {
      final repo = await pumpView(tester);
      await changeVersion(tester, '4.4');
      expect(find.text(g('snapshot_dialog_title').toUpperCase()), findsOneWidget);
      expect(find.text(g('snapshot_dialog_checkbox')), findsWidgets);
      expect(tester.widget<GhCheckbox>(find.byKey(const ValueKey('git-snapshot-checkbox'))).checked, isTrue);
      expect(recorded, isEmpty);
      await confirm(tester);
      expect(repo.calls, contains('snapshot-upgrade:4.3:4.4'));
      expect(recorded, ['4.4']);
      expect(gitHasPendingSnapshot('a'), isTrue);
    });

    testWidgets('unticking the box changes the version without a snapshot', (tester) async {
      final repo = await pumpView(tester);
      await changeVersion(tester, '4.4');
      await tester.tap(find.byKey(const ValueKey('git-snapshot-checkbox')));
      await view.settle(tester, 3);
      await confirm(tester);
      expect(repo.calls.where((c) => c.startsWith('snapshot-upgrade')), isEmpty);
      expect(recorded, ['4.4']);
    });

    testWidgets('cancelling keeps the old version and takes no snapshot', (tester) async {
      final repo = await pumpView(tester);
      await changeVersion(tester, '4.4');
      await tester.tap(find.text(ghTr('cancel')));
      await view.settle(tester, 5);
      expect(repo.calls.where((c) => c.startsWith('snapshot-upgrade')), isEmpty);
      expect(recorded, isEmpty);
    });

    testWidgets('is off when the feature is off', (tester) async {
      final repo = await pumpView(tester, on: false);
      await changeVersion(tester, '4.4');
      expect(find.text(g('snapshot_dialog_title').toUpperCase()), findsNothing);
      expect(repo.calls.where((c) => c.startsWith('snapshot-upgrade')), isEmpty);
      expect(recorded, ['4.4']);
    });

    testWidgets('a project that is not a git repo skips silently', (tester) async {
      final repo = await pumpView(tester, isRepo: false);
      await changeVersion(tester, '4.4');
      expect(find.text(g('snapshot_dialog_title').toUpperCase()), findsNothing);
      expect(repo.calls.where((c) => c.startsWith('snapshot-upgrade')), isEmpty);
      expect(recorded, ['4.4']);
    });

    testWidgets('a snapshot that fails does not block the change', (tester) async {
      await pumpView(tester, repo: FakeGitRepo()..snapshotError = 'git exploded');
      await changeVersion(tester, '4.4');
      await confirm(tester);
      expect(recorded, ['4.4']);
      expect(ghToasts.toasts.map((t) => t.message), contains(g('snapshot_failed')));
      expect(gitHasPendingSnapshot('a'), isFalse);
      await base.drainToasts(tester);
    });

    testWidgets('a skipped snapshot (nothing to tag) is not announced', (tester) async {
      await pumpView(tester, repo: FakeGitRepo()..snapshotSkipped = true);
      await changeVersion(tester, '4.4');
      await confirm(tester);
      expect(recorded, ['4.4']);
      expect(gitHasPendingSnapshot('a'), isFalse);
    });
  });

  group('banner', () {
    Future<BuildContext> host(WidgetTester tester, FakeGitRepo repo) async {
      repo.install(rust);
      return base.pumpHost(tester, settings: copySettings(baseSettings, setupComplete: true));
    }

    testWidgets('after the first open it offers Roll back, and the rollback says what it does', (tester) async {
      final repo = FakeGitRepo();
      final context = await host(tester, repo);
      final ok = gitOfferVersionSnapshot(
        context,
        projectId: 'a',
        projectName: 'Alpha',
        path: 'C:/games/a',
        from: '4.3',
        to: '4.4',
        isRepo: true,
        featureOn: true,
      );
      await base.settle(tester, 3);
      await confirm(tester);
      expect(await ok, isTrue);

      gitAnnounceUpgradeSnapshot(context, 'a');
      await base.settle(tester, 3);
      expect(find.text(g('snapshot_banner_saved').replaceAll('{{to}}', '4.4')), findsOneWidget);
      expect(find.text(g('snapshot_roll_back')), findsOneWidget);
      expect(gitHasPendingSnapshot('a'), isFalse, reason: 'shown once');

      await tester.tap(find.text(g('snapshot_roll_back')));
      await base.settle(tester, 4);
      expect(find.text(g('snapshot_rollback_title').toUpperCase()), findsOneWidget);
      expect(find.textContaining('safety snapshot'), findsOneWidget);
      expect(repo.calls.where((c) => c.startsWith('rollback-upgrade')), isEmpty, reason: 'nothing runs before the confirm');
      await tester.tap(find.text(g('snapshot_rollback_confirm')).last);
      await base.settle(tester, 4);
      expect(repo.calls, contains('rollback-upgrade:godothub/pre-4.4-20261202-1530'));
      await base.drainToasts(tester);
    });

    testWidgets('a failed rollback toasts the error', (tester) async {
      final repo = FakeGitRepo()..rollbackError = 'cannot roll back';
      final context = await host(tester, repo);
      final info = SnapshotInfo(
        skipped: false,
        reason: '',
        id: 'godothub/pre-4.4-x',
        fromVersion: '4.3',
        toVersion: '4.4',
        commit: 'abc',
        timestamp: 1790000000,
        hadChanges: false,
        dirtySnapshotId: '',
      );
      final done = gitConfirmRollback(context, path: 'C:/games/a', info: info);
      await base.settle(tester, 3);
      await tester.tap(find.text(g('snapshot_rollback_confirm')).last);
      await base.settle(tester, 4);
      expect(await done, isFalse);
      expect(ghToasts.toasts.any((t) => t.message.contains('cannot roll back')), isTrue);
      await base.drainToasts(tester);
    });

    testWidgets('nothing is announced for a project without a snapshot', (tester) async {
      final context = await host(tester, FakeGitRepo());
      gitAnnounceUpgradeSnapshot(context, 'nope');
      await base.settle(tester, 3);
      expect(find.text(g('snapshot_roll_back')), findsNothing);
    });
  });

  group('history of actions', () {
    testWidgets('lists the Godot upgrade snapshots with Roll back', (tester) async {
      final repo = FakeGitRepo(
        files: const [GitChangedFile(path: 'enemy.gd', status: ' M')],
        reflog: [FakeGitRepo.reflogEntry(0, message: 'before')],
      );
      repo.upgradeSnapshots = [
        const SnapshotInfo(
          skipped: false,
          reason: '',
          id: 'godothub/pre-4.4-20261202-1530',
          fromVersion: '4.3',
          toVersion: '4.4',
          commit: 'abc',
          timestamp: 1790000000,
          hadChanges: false,
          dirtySnapshotId: '',
        ),
      ];
      repo.install(rust);
      GitSidebar.lastTab = GitTab.changes;
      await tester.pumpWidget(const SizedBox());
      await base.pumpHost(
        tester,
        settings: copySettings(baseSettings, setupComplete: true, gitUndo: false, gitSafeDiscard: false, gitVersionSnapshot: true),
        body: SizedBox(
          width: 360,
          height: 1000,
          child: GitSidebar(project: base.demo, onClose: () {}, onRefresh: () {}),
        ),
      );
      await base.settle(tester);
      await tester.tap(find.byKey(const ValueKey('git-more-menu')));
      await base.settle(tester, 4);
      await tester.tap(find.text(g('history_of_actions')));
      await base.settle(tester, 4);
      expect(find.text(g('history_upgrades')), findsOneWidget);
      expect(find.text('Before Godot 4.4'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('git-upgrade-rollback-godothub/pre-4.4-20261202-1530')));
      await base.settle(tester, 4);
      await tester.tap(find.text(g('snapshot_rollback_confirm')).last);
      await base.settle(tester, 4);
      expect(repo.calls, contains('rollback-upgrade:godothub/pre-4.4-20261202-1530'));
      await base.drainToasts(tester);
    });
  });
}
