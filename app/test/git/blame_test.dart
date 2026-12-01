import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:godothub/git/git_diff_pane.dart';
import 'package:godothub/git/git_sidebar.dart';
import 'package:godothub/logic/settings_copy.dart';
import 'package:godothub/src/rust/api/types.dart';
import 'package:godothub/src/ui_prefs.dart';
import 'package:godothub/ui/core/i18n.dart';
import 'package:material_ui/material_ui.dart';

import '../projects/project_actions_test.dart' as base;
import '../support/fake_git.dart';
import '../support/fake_rust.dart';
import '../titlebar_test.dart' show baseSettings;
import '../ui/i18n_setup.dart';

String g(String key, [Map<String, Object?> args = const {}]) => ghTr('git:$key', args: args);

GitDiffLine l(String kind, String content) => GitDiffLine(kind: kind, content: content);

const hashAda = 'abc1234deadbeef0000000000000000000000000';
const hashBob = 'def5678deadbeef0000000000000000000000000';

BlameRange committed(int start, int count, String author, String hash, String summary) => BlameRange(
  start: start,
  count: count,
  hash: hash,
  author: author,
  time: DateTime.now().subtract(const Duration(days: 3)).millisecondsSinceEpoch ~/ 1000,
  summary: summary,
  uncommitted: false,
  boundary: false,
);

BlameRange notCommitted(int start, int count) =>
    BlameRange(start: start, count: count, hash: '', author: '', time: 0, summary: '', uncommitted: true, boundary: false);

/// Rows: 0 header, 1 a (line 2), 2 -b, 3 +B (line 3), 4 c (line 4), 5 d (line 5).
GitDiffResult sampleDiff() => GitDiffResult(
  hunks: [
    GitDiffHunk(
      oldStart: 2,
      oldLines: 4,
      newStart: 2,
      newLines: 4,
      lines: [l('context', 'a'), l('delete', 'b'), l('add', 'B'), l('context', 'c'), l('context', 'd')],
    ),
  ],
);

List<BlameRange> sampleBlame() => [
  committed(1, 2, 'Ada Lovelace', hashAda, 'Add the player'),
  notCommitted(3, 1),
  committed(4, 40, 'Bob Stone', hashBob, 'Tune the jump'),
];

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

  Future<void> pumpPane(
    WidgetTester tester,
    FakeGitRepo repo, {
    GitChangedFile file = const GitChangedFile(path: 'player.gd', status: ' M'),
    bool staged = false,
    String? blameRev,
    ValueChanged<String>? onOpenCommit,
    double width = 700,
    TextDirection direction = TextDirection.ltr,
  }) async {
    repo.install(rust);
    await tester.pumpWidget(const SizedBox());
    await base.pumpHost(
      tester,
      settings: copySettings(baseSettings, setupComplete: true),
      body: Directionality(
        textDirection: direction,
        child: SizedBox(
          width: width,
          height: 500,
          child: GitDiffPane(projectPath: base.demo.path, file: file, staged: staged, blameRev: blameRev, onOpenCommit: onOpenCommit),
        ),
      ),
    );
    await base.settle(tester);
  }

  FakeGitRepo repoWith({String status = ' M'}) =>
      FakeGitRepo(
          files: [GitChangedFile(path: 'player.gd', status: status)],
        )
        ..diff = sampleDiff()
        ..blames = {'player.gd': sampleBlame()};

  Future<void> toggle(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('git-blame-toggle')));
    await base.settle(tester);
  }

  group('blame gutter', () {
    testWidgets('blame returns the author, hash and line ranges next to the diff lines', (tester) async {
      final repo = repoWith();
      await pumpPane(tester, repo);
      expect(find.byKey(const ValueKey('git-blame-author')), findsNothing, reason: 'off until asked for');
      expect(repo.blameCalls, isEmpty);

      await toggle(tester);

      expect(repo.blameCalls, ['player.gd:'], reason: 'the unstaged side blames the work tree');
      expect(find.text('AL'), findsOneWidget);
      expect(find.text('abc1234'), findsOneWidget);
      expect(find.text('BS'), findsOneWidget);
      expect(find.text('def5678'), findsOneWidget);
      expect(find.text(g('blame_age_days', {'n': 3})), findsNWidgets(2));
      expect(find.byKey(const ValueKey('git-blame-uncommitted')), findsOneWidget, reason: 'the added line is not committed');
      // The deleted line has no line in the file, so it has no cell content; the ranges after it are not repeated.
      expect(find.byKey(const ValueKey('git-blame-range:1')), findsOneWidget);
      expect(find.byKey(const ValueKey('git-blame-range:4')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('clicking a range opens its commit, an uncommitted one does nothing', (tester) async {
      final opened = <String>[];
      await pumpPane(tester, repoWith(), onOpenCommit: opened.add);
      await toggle(tester);
      await tester.tap(find.byKey(const ValueKey('git-blame-range:1')));
      await tester.pump();
      expect(opened, [hashAda]);
      await tester.tap(find.byKey(const ValueKey('git-blame-uncommitted')));
      await tester.pump();
      expect(opened, [hashAda]);
    });

    testWidgets('a range hovered shows its summary, author and hash in the tooltip', (tester) async {
      await pumpPane(tester, repoWith());
      await toggle(tester);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(find.byKey(const ValueKey('git-blame-range:1'))));
      await tester.pump(const Duration(seconds: 1));
      expect(find.textContaining('Add the player'), findsOneWidget);
      expect(find.textContaining('Ada Lovelace'), findsWidgets);
    });

    testWidgets('the staged side blames HEAD and reads the rows by their old line numbers', (tester) async {
      final repo = repoWith(status: 'M ')
        ..stagedDiff = sampleDiff()
        ..blames = {
          'player.gd': [
            committed(1, 2, 'Ada Lovelace', hashAda, 'Add the player'),
            committed(3, 40, 'Bob Stone', hashBob, 'Tune the jump'),
          ],
        };
      await pumpPane(
        tester,
        repo,
        file: const GitChangedFile(path: 'player.gd', status: 'M '),
        staged: true,
      );
      await toggle(tester);
      expect(repo.blameCalls, ['player.gd:HEAD']);
      expect(find.text('AL'), findsOneWidget, reason: 'context line a is old line 2');
      expect(
        find.text('BS'),
        findsNWidgets(2),
        reason: 'deleted line b is old line 3; the added line has none in HEAD, so c starts the range again',
      );
    });

    testWidgets('a given revision is blamed whole and matched by new line numbers', (tester) async {
      final repo = repoWith();
      await pumpPane(tester, repo, blameRev: 'v1.0');
      await toggle(tester);
      expect(repo.blameCalls, ['player.gd:v1.0']);
      expect(find.text('BS'), findsOneWidget);
    });

    testWidgets('a long file shows a note instead of a wall of ranges', (tester) async {
      final repo = repoWith()
        ..blames = {
          'player.gd': [committed(1, 30000, 'Ada Lovelace', hashAda, 'Big')],
        };
      await pumpPane(tester, repo);
      await toggle(tester);
      expect(find.text(g('blame_too_large')), findsOneWidget);
      expect(find.byKey(const ValueKey('git-blame-author')), findsNothing);
      expect(find.text('a'), findsOneWidget, reason: 'the diff itself still shows');
    });

    testWidgets('a failed blame says why and the diff stays readable', (tester) async {
      final repo = repoWith()..blameError = 'boom';
      await pumpPane(tester, repo);
      await toggle(tester);
      expect(find.text(g('blame_failed', {'error': 'boom'})), findsOneWidget);
      expect(find.text('a'), findsOneWidget);
    });

    testWidgets('toggling again hides the gutter', (tester) async {
      await pumpPane(tester, repoWith());
      await toggle(tester);
      expect(find.text('AL'), findsOneWidget);
      await toggle(tester);
      expect(find.text('AL'), findsNothing);
    });

    testWidgets('new and deleted files have no history to blame', (tester) async {
      await pumpPane(
        tester,
        repoWith(),
        file: const GitChangedFile(path: 'player.gd', status: '??'),
      );
      expect(find.byKey(const ValueKey('git-blame-toggle')), findsNothing);
      await pumpPane(
        tester,
        repoWith(),
        file: const GitChangedFile(path: 'player.gd', status: ' D'),
      );
      expect(find.byKey(const ValueKey('git-blame-toggle')), findsNothing);
      await pumpPane(
        tester,
        repoWith(),
        file: const GitChangedFile(path: 'player.gd', status: 'A '),
        staged: true,
      );
      expect(find.byKey(const ValueKey('git-blame-toggle')), findsNothing);
    });

    testWidgets('renders in a narrow right to left pane without overflowing', (tester) async {
      await pumpPane(tester, repoWith(), width: 320, direction: TextDirection.rtl);
      await toggle(tester);
      expect(find.text('AL'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
