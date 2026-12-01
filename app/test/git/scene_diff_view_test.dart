import 'package:flutter_test/flutter_test.dart';
import 'package:godothub/git/git_sidebar.dart';
import 'package:godothub/git/scene_diff_view.dart';
import 'package:godothub/logic/settings_copy.dart';
import 'package:godothub/modals/commit_details_modal.dart';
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

String g(String key, [Map<String, Object?> args = const {}]) => ghTr('git:$key', args: args);

const demoDiff = SceneDiff(
  nodes: [
    NodeChange(
      path: 'Player/Sprite2D',
      name: 'Sprite2D',
      type: 'Sprite2D',
      kind: NodeChangeKind.changed,
      props: [PropChange(key: 'position', old: 'Vector2(64, 96)', new_: 'Vector2(80, 96)')],
    ),
    NodeChange(path: 'Player/Coin', name: 'Coin', type: 'Area2D', kind: NodeChangeKind.added, props: []),
    NodeChange(path: 'Enemy', name: 'Enemy', type: 'Node2D', kind: NodeChangeKind.removed, props: []),
    NodeChange(path: 'Boss', name: 'Boss', oldPath: 'Slime', oldName: 'Slime', type: 'Node2D', kind: NodeChangeKind.renamed, props: []),
    NodeChange(
      path: '.',
      name: 'Level',
      type: 'Node2D',
      kind: NodeChangeKind.changed,
      props: [PropChange(key: 'speed', old: null, new_: '120.0')],
    ),
  ],
  resources: [
    ResChange(
      kind: ChangeKind.changed,
      resKind: ResKind.sub,
      id: 'RectangleShape2D_x1',
      type: 'RectangleShape2D',
      props: [PropChange(key: 'size', old: 'Vector2(32, 48)', new_: 'Vector2(32, 64)')],
    ),
    ResChange(kind: ChangeKind.added, resKind: ResKind.ext, id: '3_abc', type: 'Texture2D', path: 'res://art/hero.png', props: []),
  ],
  connections: [
    ConnChange(kind: ChangeKind.added, signal: 'body_entered', from: 'Player', to: '.', method: '_on_player_body_entered', props: []),
  ],
);

SceneDiff longNames() => SceneDiff(
  nodes: [
    NodeChange(
      path: 'VeryLongParentNodeName/AnotherVeryLongChildNodeName/TheDeepestNodeWithAnAbsurdlyLongNameForTesting',
      name: 'TheDeepestNodeWithAnAbsurdlyLongNameForTesting',
      oldPath: 'Old/PathThatIsAlsoQuiteLongToForceWrappingInTheCard',
      oldName: 'Old',
      type: 'CharacterBody2DWithAVeryLongTypeName',
      instance: 'res://some/deeply/nested/folder/structure/enemy_variant_scene.tscn',
      kind: NodeChangeKind.renamed,
      props: [
        PropChange(
          key: 'a_property_key_that_is_very_long',
          old: 'PackedVector2Array(${List.generate(40, (i) => '$i, $i').join(', ')})',
          new_: 'Vector2(1, 2)',
        ),
      ],
    ),
  ],
  resources: [],
  connections: [
    ConnChange(
      kind: ChangeKind.removed,
      signal: 'a_really_long_signal_name_that_keeps_going',
      from: 'Some/Very/Long/Path/To/Emitter',
      to: 'Some/Very/Long/Path/To/Receiver',
      method: '_on_some_really_long_method_name',
      props: [],
    ),
  ],
);

GitDiffHunk hunk() => const GitDiffHunk(
  oldStart: 1,
  oldLines: 1,
  newStart: 1,
  newLines: 1,
  lines: [
    GitDiffLine(kind: 'delete', content: 'position = Vector2(64, 96)'),
    GitDiffLine(kind: 'add', content: 'position = Vector2(80, 96)'),
  ],
);

Widget view(SceneDiff diff, {double width = 400, double scale = 1, TextDirection direction = TextDirection.ltr}) => Builder(
  builder: (context) => MediaQuery(
    data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
    child: Directionality(
      textDirection: direction,
      child: SizedBox(
        width: width,
        height: 700,
        child: SceneDiffView(diff: diff),
      ),
    ),
  ),
);

Widget sidebar() => SizedBox(
  width: 1000,
  height: 1000,
  child: GitSidebar(
    project: base.demo,
    onClose: () {},
    onRefresh: () {},
    layout: const GitSidebarLayout(expanded: true, canExpand: true, listWidth: 360),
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
    SceneDiffMode.scene = true;
  });

  String propText(WidgetTester tester, String key) => tester.widget<Text>(find.byKey(ValueKey(key))).textSpan!.toPlainText();

  group('SceneDiffView', () {
    testWidgets('lists Player/Sprite2D with the position old and new', (tester) async {
      await base.pumpHost(tester, body: view(demoDiff));
      expect(find.byKey(const ValueKey('scene-node-title:Player/Sprite2D')), findsOneWidget);
      expect(propText(tester, 'scene-prop:Player/Sprite2D:position'), 'position  Vector2(64, 96) → Vector2(80, 96)');
      expect(find.text('Sprite2D  ·  ${g('scene_changed')}'), findsNothing, reason: 'kind and type are separate texts');
      expect(find.text(g('scene_changed')), findsWidgets);
    });

    testWidgets('groups nodes, resources and connections with counts and shows every kind', (tester) async {
      await base.pumpHost(tester, body: view(demoDiff), size: const Size(1000, 1800));
      expect(find.text('${g('scene_nodes')} (5)'), findsOneWidget);
      expect(find.text('${g('scene_resources')} (2)'), findsOneWidget);
      expect(find.text('${g('scene_connections')} (1)'), findsOneWidget);
      expect(find.text(g('scene_added')), findsWidgets);
      expect(find.text(g('scene_removed')), findsOneWidget);
      expect(find.text(g('scene_renamed')), findsOneWidget);
      // the root shows its name, a rename says what it was, an added property has no old value
      expect(find.byKey(const ValueKey('scene-node-title:.')), findsOneWidget);
      expect(tester.widget<Text>(find.byKey(const ValueKey('scene-node-title:.'))).data, 'Level');
      expect(find.textContaining(g('scene_was', {'path': 'Slime'})), findsOneWidget);
      expect(propText(tester, 'scene-prop:.:speed'), 'speed  + 120.0');
      // resources and connections
      expect(find.text('res://art/hero.png'), findsOneWidget);
      expect(propText(tester, 'scene-res-prop:res0:size'), 'size  Vector2(32, 48) → Vector2(32, 64)');
      expect(find.text('body_entered'), findsOneWidget);
      expect(find.text('Player → .  ·  _on_player_body_entered()'), findsOneWidget);
    });

    for (final c in [
      (name: 'width 280', width: 280.0, scale: 1.0, dir: TextDirection.ltr),
      (name: 'width 280 at 1.3x text', width: 280.0, scale: 1.3, dir: TextDirection.ltr),
      (name: 'width 280 RTL', width: 280.0, scale: 1.0, dir: TextDirection.rtl),
      (name: 'width 280 RTL at 1.3x text', width: 280.0, scale: 1.3, dir: TextDirection.rtl),
    ]) {
      testWidgets('does not overflow at ${c.name}', (tester) async {
        for (final diff in [demoDiff, longNames()]) {
          await base.pumpHost(
            tester,
            body: view(diff, width: c.width, scale: c.scale, direction: c.dir),
            size: const Size(1000, 1800),
          );
          expect(tester.takeException(), isNull, reason: c.name);
        }
      });
    }

    testWidgets('code stays left to right and keeps one arrow direction in an RTL layout', (tester) async {
      await base.pumpHost(tester, body: view(demoDiff, direction: TextDirection.rtl));
      expect(propText(tester, 'scene-prop:Player/Sprite2D:position'), 'position  Vector2(64, 96) → Vector2(80, 96)');
      final directions = tester.widgetList<Directionality>(
        find.ancestor(of: find.byKey(const ValueKey('scene-prop:Player/Sprite2D:position')), matching: find.byType(Directionality)),
      );
      expect(directions.first.textDirection, TextDirection.ltr);
    });

    testWidgets('the mode bar and the fallback note fit at 280 in every direction and scale', (tester) async {
      for (final dir in TextDirection.values) {
        for (final scale in [1.0, 1.3]) {
          await base.pumpHost(
            tester,
            body: MediaQuery(
              data: MediaQueryData(textScaler: TextScaler.linear(scale)),
              child: Directionality(
                textDirection: dir,
                child: SizedBox(
                  width: 280,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SceneModeBar(scene: true, onChanged: (_) {}),
                      const SceneFallbackNote(
                        reason: 'old: line 3042: unterminated header with a very long explanation of what went wrong',
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
          expect(tester.takeException(), isNull, reason: '$dir $scale');
        }
      }
    });
  });

  group('scene view in the diff pane', () {
    Future<FakeGitRepo> pump(WidgetTester tester, FakeGitRepo repo, {bool sceneOn = true}) async {
      repo.install(rust);
      await tester.pumpWidget(const SizedBox());
      await base.pumpHost(
        tester,
        settings: copySettings(baseSettings, setupComplete: true, gitSceneDiff: sceneOn),
        body: sidebar(),
      );
      await base.settle(tester);
      return repo;
    }

    FakeGitRepo repoWith(List<GitChangedFile> files, {SceneDiff? scene}) => FakeGitRepo(files: files)
      ..diff = GitDiffResult(hunks: [hunk()])
      ..sceneDiffs = {'player.tscn': scene ?? demoDiff};

    Future<void> open(WidgetTester tester, String key) async {
      await tester.tap(find.byKey(ValueKey(key)));
      await base.settle(tester);
    }

    testWidgets('an unstaged scene file shows the scene view, index against the working tree', (tester) async {
      final repo = await pump(tester, repoWith(const [GitChangedFile(path: 'player.tscn', status: ' M')]));
      await open(tester, 'u:player.tscn');
      expect(repo.sceneCalls, ['player.tscn::0..WORKTREE']);
      expect(find.byKey(const ValueKey('scene-node-title:Player/Sprite2D')), findsOneWidget);
      expect(find.byKey(const ValueKey('scene-mode')), findsOneWidget);
    });

    testWidgets('a staged scene file compares HEAD against the index', (tester) async {
      final repo = await pump(tester, repoWith(const [GitChangedFile(path: 'player.tscn', status: 'M ')]));
      await open(tester, 's:player.tscn');
      expect(repo.sceneCalls, ['player.tscn:HEAD..:0']);
      expect(find.byKey(const ValueKey('scene-node-title:Player/Sprite2D')), findsOneWidget);
    });

    testWidgets('the Text toggle shows the raw hunks and is remembered for the next file', (tester) async {
      final repo = await pump(
        tester,
        repoWith(const [GitChangedFile(path: 'player.tscn', status: ' M'), GitChangedFile(path: 'enemy.tscn', status: ' M')]),
      );
      await open(tester, 'u:player.tscn');
      await tester.tap(find.byKey(const ValueKey('segment:text')));
      await base.settle(tester);
      expect(find.text('position = Vector2(80, 96)'), findsOneWidget);
      expect(find.byKey(const ValueKey('scene-node-title:Player/Sprite2D')), findsNothing);
      expect(SceneDiffMode.scene, isFalse);

      await open(tester, 'u:enemy.tscn');
      expect(find.text('position = Vector2(80, 96)'), findsOneWidget, reason: 'the choice carries over');
      expect(repo.sceneCalls, ['player.tscn::0..WORKTREE']);

      await tester.tap(find.byKey(const ValueKey('segment:scene')));
      await base.settle(tester);
      expect(repo.sceneCalls.last, 'enemy.tscn::0..WORKTREE');
    });

    testWidgets('a broken file shows the fallback note above the text diff', (tester) async {
      await pump(
        tester,
        repoWith(const [
          GitChangedFile(path: 'player.tscn', status: ' M'),
        ], scene: const SceneDiff(nodes: [], resources: [], connections: [], fallbackReason: 'new: line 3: unterminated header')),
      );
      await open(tester, 'u:player.tscn');
      expect(find.byKey(const ValueKey('scene-fallback')), findsOneWidget);
      expect(find.text(g('scene_fallback')), findsOneWidget);
      expect(find.text('new: line 3: unterminated header'), findsOneWidget);
      expect(find.text('position = Vector2(80, 96)'), findsOneWidget, reason: 'the text diff stays visible');
      expect(tester.takeException(), isNull);
    });

    testWidgets('a scene with only formatting changes says so', (tester) async {
      await pump(
        tester,
        repoWith(const [
          GitChangedFile(path: 'player.tscn', status: ' M'),
        ], scene: const SceneDiff(nodes: [], resources: [], connections: [])),
      );
      await open(tester, 'u:player.tscn');
      expect(find.text(g('scene_no_changes')), findsOneWidget);
    });

    testWidgets('other files and a turned off setting keep the plain text diff', (tester) async {
      final repo = await pump(tester, repoWith(const [GitChangedFile(path: 'player.gd', status: ' M')]));
      await open(tester, 'u:player.gd');
      expect(find.byKey(const ValueKey('scene-mode')), findsNothing);
      expect(repo.sceneCalls, isEmpty);

      final off = await pump(tester, repoWith(const [GitChangedFile(path: 'player.tscn', status: ' M')]), sceneOn: false);
      await open(tester, 'u:player.tscn');
      expect(find.byKey(const ValueKey('scene-mode')), findsNothing);
      expect(off.sceneCalls, isEmpty);
      expect(find.text('position = Vector2(80, 96)'), findsOneWidget);
    });
  });

  group('scene view from History', () {
    testWidgets('a commit lists a Scene action for its .tscn files that opens the scene diff against the first parent', (tester) async {
      final repo = FakeGitRepo()..sceneDiffs = {'level.tscn': demoDiff};
      repo.install(rust);
      rust.on(
        'crateApiGitGitShowCommit',
        ({required String path, required String hash}) async => GitCommitDetails(
          hash: 'abcdef1234',
          message: 'Move the coin',
          author: 'Ryko',
          date: '2026-12-01',
          files: const [
            GitCommitFile(path: 'level.tscn', status: 'M'),
            GitCommitFile(path: 'enemy.gd', status: 'M'),
          ],
          diff: GitDiffResult(hunks: [hunk()]),
        ),
      );
      await base.openModal(tester, (close) => CommitDetailsModal(projectPath: 'C:/games/demo', hash: 'abcdef1234', onClose: close));
      expect(find.byKey(const ValueKey('commit-scene:level.tscn')), findsOneWidget);
      expect(find.byKey(const ValueKey('commit-scene:enemy.gd')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('commit-scene:level.tscn')));
      await base.settle(tester);
      expect(repo.sceneCalls, ['level.tscn:abcdef1234^..abcdef1234']);
      expect(find.byKey(const ValueKey('scene-node-title:Player/Sprite2D')), findsOneWidget);
    });
  });

  testWidgets('the node icon follows the node type', (tester) async {
    expect(sceneNodeIcon('Sprite2D'), sceneNodeIcon('TextureRect'));
    expect(sceneNodeIcon(null), isNot(sceneNodeIcon('Camera2D')));
  });
}
