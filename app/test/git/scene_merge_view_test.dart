import 'package:flutter_test/flutter_test.dart';
import 'package:godothub/git/git_sidebar.dart';
import 'package:godothub/logic/settings_copy.dart';
import 'package:godothub/shell/git_sidebar_overlay.dart';
import 'package:godothub/src/rust/api/types.dart';
import 'package:godothub/src/ui_prefs.dart';
import 'package:godothub/ui/core/button.dart';
import 'package:godothub/ui/core/i18n.dart';
import 'package:material_ui/material_ui.dart';

import '../projects/project_actions_test.dart' as base;
import '../support/fake_git.dart';
import '../support/fake_rust.dart';
import '../titlebar_test.dart' show baseSettings;
import '../ui/i18n_setup.dart';

String g(String key, [Map<String, Object?> args = const {}]) => ghTr('git:$key', args: args);

const health = NodeConflict(
  path: 'Enemy',
  key: 'health',
  kind: ConflictKind.property,
  ours: '5',
  theirs: '9',
  base: '3',
  oursRaw: '5',
  theirsRaw: '9',
);

const boss = NodeConflict(path: 'Boss', kind: ConflictKind.node, ours: 'Node2D\nhealth = 10', theirs: 'Node2D\nhealth = 99');

const gone = NodeConflict(
  path: 'Player/Hat',
  kind: ConflictKind.node,
  theirs: 'Sprite2D\ntexture = ExtResource("res://hat.png")',
  base: 'Sprite2D',
);

const auto = NodeChange(
  path: 'Player/Sprite2D',
  name: 'Sprite2D',
  type: 'Sprite2D',
  kind: NodeChangeKind.changed,
  props: [PropChange(key: 'scale', old: 'Vector2(1, 1)', new_: 'Vector2(2, 2)')],
);

SceneMerge merge(List<NodeConflict> conflicts, {List<NodeChange> changes = const [auto], String? fallback}) =>
    SceneMerge(autoResolved: changes, autoResources: const [], autoConnections: const [], conflicts: conflicts, fallbackReason: fallback);

Widget sidebar({double width = 1000, double height = 1000, bool expanded = true}) => SizedBox(
  width: width,
  height: height,
  child: GitSidebar(
    project: base.demo,
    onClose: () {},
    onRefresh: () {},
    layout: GitSidebarLayout(expanded: expanded, canExpand: expanded, listWidth: 360),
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

  FakeGitRepo conflicted(SceneMerge m, {List<String> extra = const []}) => FakeGitRepo(
    merging: true,
    conflicts: ['level.tscn', ...extra],
    files: [
      const GitChangedFile(path: 'level.tscn', status: 'UU'),
      for (final f in extra) GitChangedFile(path: f, status: 'UU'),
    ],
  )..sceneMerges = {'level.tscn': m};

  Future<void> pump(
    WidgetTester tester,
    FakeGitRepo repo, {
    bool mergeOn = true,
    Size size = const Size(1400, 1000),
    Widget? body,
    double scale = 1,
    TextDirection direction = TextDirection.ltr,
  }) async {
    repo.install(rust);
    await tester.pumpWidget(const SizedBox());
    await base.pumpHost(
      tester,
      settings: copySettings(baseSettings, setupComplete: true, gitSceneMerge: mergeOn),
      size: size,
      body: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
          child: Directionality(textDirection: direction, child: body ?? sidebar()),
        ),
      ),
    );
    await base.settle(tester);
  }

  Future<void> openResolver(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('git-resolve-by-node:level.tscn')));
    await base.settle(tester);
  }

  Future<void> tapKey(WidgetTester tester, String key) async {
    await tester.ensureVisible(find.byKey(ValueKey(key)));
    await tester.tap(find.byKey(ValueKey(key)));
    await base.settle(tester);
  }

  String textOf(WidgetTester tester, String key) => tester.widget<Text>(find.byKey(ValueKey(key))).data!;

  bool applyEnabled(WidgetTester tester) => tester.widget<GhButton>(find.byKey(const ValueKey('merge-apply'))).onPressed != null;

  group('entry points', () {
    testWidgets('the merge banner offers Resolve by node for a conflicted scene and keeps the text options', (tester) async {
      await pump(tester, conflicted(merge([health]), extra: ['player.gd']));
      expect(find.byKey(const ValueKey('git-resolve-by-node:level.tscn')), findsOneWidget);
      expect(find.byKey(const ValueKey('git-resolve-by-node:player.gd')), findsNothing, reason: 'only scenes and resources');
      expect(find.text(g('use_ours')), findsWidgets);
      expect(find.text(g('use_theirs')), findsWidgets);
      expect(find.text(g('i_resolved')), findsWidgets);
    });

    testWidgets('the conflicted row in the Changes list has the action too', (tester) async {
      await pump(tester, conflicted(merge([health])));
      expect(find.byKey(const ValueKey('git-row-resolve-by-node:level.tscn')), findsOneWidget);
    });

    testWidgets('both are hidden when Scene merge is switched off', (tester) async {
      await pump(tester, conflicted(merge([health])), mergeOn: false);
      expect(find.byKey(const ValueKey('git-resolve-by-node:level.tscn')), findsNothing);
      expect(find.byKey(const ValueKey('git-row-resolve-by-node:level.tscn')), findsNothing);
      expect(find.text(g('use_ours')), findsWidgets);
    });
  });

  group('resolver', () {
    testWidgets('lists the conflicts per node and Apply stays disabled until all are chosen', (tester) async {
      final repo = conflicted(merge([health, boss, gone]));
      await pump(tester, repo);
      await openResolver(tester);
      expect(find.byKey(const ValueKey('merge:Enemy:health:title')), findsOneWidget);
      expect(textOf(tester, 'merge:Enemy:health:title'), 'Enemy  ·  health');
      expect(textOf(tester, 'merge:Enemy:health:ours-value'), '5');
      expect(textOf(tester, 'merge:Enemy:health:theirs-value'), '9');
      expect(textOf(tester, 'merge:Enemy:health:base-value'), '3');
      expect(find.text('${g('scene_merge_conflicts')} (3)'), findsOneWidget);
      expect(textOf(tester, 'merge:Player/Hat::ours-value'), g('scene_merge_deleted'));
      expect(find.byKey(const ValueKey('merge:Enemy:health:custom')), findsOneWidget);
      expect(find.byKey(const ValueKey('merge:Boss::custom')), findsNothing, reason: 'a whole node has no custom value');
      expect(textOf(tester, 'merge-progress'), g('scene_merge_progress', {'done': 0, 'total': 3}));
      expect(applyEnabled(tester), isFalse);

      await tapKey(tester, 'merge:Enemy:health:ours');
      await tapKey(tester, 'merge:Boss::theirs');
      expect(textOf(tester, 'merge-progress'), g('scene_merge_progress', {'done': 2, 'total': 3}));
      expect(applyEnabled(tester), isFalse);

      await tapKey(tester, 'merge:Player/Hat::ours');
      expect(textOf(tester, 'merge-progress'), g('scene_merge_progress', {'done': 3, 'total': 3}));
      expect(applyEnabled(tester), isTrue);

      await tapKey(tester, 'merge-apply');
      final sent = repo.sceneMergeApplied['level.tscn']!;
      expect(sent.map((r) => (r.path, r.key, r.choice, r.custom)).toList(), [
        ('Enemy', 'health', MergeChoice.ours, null),
        ('Boss', null, MergeChoice.theirs, null),
        ('Player/Hat', null, MergeChoice.ours, null),
      ]);
      expect(find.byKey(const ValueKey('merge-apply')), findsNothing, reason: 'the modal closes');
      await base.drainToasts(tester);
    });

    testWidgets('choosing theirs for a property updates the preview of the result', (tester) async {
      await pump(tester, conflicted(merge([health])));
      await openResolver(tester);
      expect(find.byKey(const ValueKey('merge:Enemy:health:result')), findsNothing);
      await tapKey(tester, 'merge:Enemy:health:ours');
      expect(textOf(tester, 'merge:Enemy:health:result'), '5');
      await tapKey(tester, 'merge:Enemy:health:theirs');
      expect(textOf(tester, 'merge:Enemy:health:result'), '9');
      expect(applyEnabled(tester), isTrue);
    });

    testWidgets('a custom value starts from the ours text, is part of the result and is sent with the choice', (tester) async {
      final repo = conflicted(merge([health]));
      await pump(tester, repo);
      await openResolver(tester);
      await tapKey(tester, 'merge:Enemy:health:custom');
      final field = find.byKey(const ValueKey('merge:Enemy:health:custom-input'));
      expect(field, findsOneWidget);
      expect(tester.widget<EditableText>(find.descendant(of: field, matching: find.byType(EditableText))).controller.text, '5');
      await tester.enterText(find.descendant(of: field, matching: find.byType(EditableText)), '7');
      await base.settle(tester);
      expect(textOf(tester, 'merge:Enemy:health:result'), '7');
      await tester.enterText(find.descendant(of: field, matching: find.byType(EditableText)), '   ');
      await base.settle(tester);
      expect(applyEnabled(tester), isFalse, reason: 'an empty custom value is not a choice');
      await tester.enterText(find.descendant(of: field, matching: find.byType(EditableText)), '7');
      await base.settle(tester);
      await tapKey(tester, 'merge-apply');
      final sent = repo.sceneMergeApplied['level.tscn']!.single;
      expect((sent.choice, sent.custom), (MergeChoice.custom, '7'));
      await base.drainToasts(tester);
    });

    testWidgets('shows what merged on its own and, with no conflicts, lets Apply go straight away', (tester) async {
      final repo = conflicted(merge(const []));
      await pump(tester, repo);
      await openResolver(tester);
      expect(find.byKey(const ValueKey('merge-clean')), findsOneWidget);
      expect(find.text('${g('scene_merge_auto')} (1)'), findsOneWidget);
      expect(find.byKey(const ValueKey('scene-node-title:Player/Sprite2D')), findsOneWidget);
      expect(applyEnabled(tester), isTrue);
      await tapKey(tester, 'merge-apply');
      expect(repo.sceneMergeApplied['level.tscn'], isEmpty);
      await base.drainToasts(tester);
    });

    testWidgets('a file that cannot be merged by node says so, keeps Apply off and leaves the text options', (tester) async {
      await pump(tester, conflicted(merge(const [], changes: const [], fallback: 'ours: line 3: unterminated header')));
      await openResolver(tester);
      expect(find.byKey(const ValueKey('merge-fallback')), findsOneWidget);
      expect(find.text(g('scene_merge_fallback')), findsOneWidget);
      expect(find.text('ours: line 3: unterminated header'), findsOneWidget);
      expect(applyEnabled(tester), isFalse);
      await tapKey(tester, 'merge-cancel');
      expect(find.byKey(const ValueKey('merge-fallback')), findsNothing);
      expect(find.text(g('use_ours')), findsWidgets);
    });

    testWidgets('a failed apply shows the reason, keeps the choices and leaves the modal open', (tester) async {
      final repo = conflicted(merge([health]))..sceneMergeError = 'the merged file would not parse';
      await pump(tester, repo);
      await openResolver(tester);
      await tapKey(tester, 'merge:Enemy:health:theirs');
      await tapKey(tester, 'merge-apply');
      expect(find.textContaining('the merged file would not parse'), findsOneWidget);
      expect(find.byKey(const ValueKey('merge-apply')), findsOneWidget);
      expect(textOf(tester, 'merge:Enemy:health:result'), '9');
      expect(repo.sceneMergeApplied, isEmpty);
    });
  });

  group('layout', () {
    for (final c in [
      (name: 'width 280', scale: 1.0, dir: TextDirection.ltr),
      (name: 'width 280 at 1.3x text', scale: 1.3, dir: TextDirection.ltr),
      (name: 'width 280 RTL', scale: 1.0, dir: TextDirection.rtl),
      (name: 'width 280 RTL at 1.3x text', scale: 1.3, dir: TextDirection.rtl),
    ]) {
      testWidgets('the resolver does not overflow at ${c.name}', (tester) async {
        const long = NodeConflict(
          path: 'VeryLongParentNodeName/AnotherVeryLongChildNodeName/TheDeepestNodeWithAnAbsurdlyLongNameForTesting',
          key: 'a_property_key_that_is_very_long',
          kind: ConflictKind.property,
          ours: 'PackedVector2Array(0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13, 14, 14)',
          theirs: 'Vector2(1, 2)',
          base: null,
          oursRaw: 'x',
        );
        final repo = conflicted(merge([long, health, boss, gone]));
        await pump(
          tester,
          repo,
          size: const Size(280, 900),
          body: sidebar(width: 280, height: 900, expanded: false),
          scale: c.scale,
          direction: c.dir,
        );
        expect(tester.takeException(), isNull, reason: 'banner ${c.name}');
        await tester.tap(find.byKey(const ValueKey('git-resolve-by-node:level.tscn')));
        await base.settle(tester);
        expect(tester.takeException(), isNull, reason: 'resolver ${c.name}');
        await tapKey(tester, '${'merge:${long.path}:${long.key}'}:custom');
        expect(tester.takeException(), isNull, reason: 'custom ${c.name}');
      });
    }
  });
}
