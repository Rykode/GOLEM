import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:godothub/git/git_sidebar.dart';
import 'package:godothub/git/scene_diff_view.dart';
import 'package:godothub/logic/settings_copy.dart';
import 'package:godothub/design/design.dart';
import 'package:godothub/modals/commit_details_modal.dart';
import 'package:godothub/shell/git_sidebar_overlay.dart';
import 'package:godothub/src/rust/api/types.dart';
import 'package:godothub/src/ui_prefs.dart';
import 'package:godothub/ui/core/i18n.dart';
import 'package:godothub/ui/core/tooltip.dart';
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

  String title(WidgetTester tester, String key) => tester.widget<Text>(find.byKey(ValueKey(key))).textSpan!.toPlainText();
  String data(WidgetTester tester, String key) => tester.widget<Text>(find.byKey(ValueKey(key))).data!;
  String tip(WidgetTester tester, String key) => tester.widget<GhTooltip>(find.byKey(ValueKey(key))).message!;

  group('SceneDiffView', () {
    testWidgets('lists Player/Sprite2D by its own name with the position old and new', (tester) async {
      await base.pumpHost(tester, body: view(demoDiff));
      expect(title(tester, 'scene-node-title:Player/Sprite2D'), 'Sprite2D   Sprite2D', reason: 'the name, then its type');
      expect(data(tester, 'scene-prop:Player/Sprite2D:position:old'), 'Vector2(64, 96)');
      expect(data(tester, 'scene-prop:Player/Sprite2D:position:new'), 'Vector2(80, 96)');
      expect(find.text(g('scene_changed')), findsNothing, reason: 'no state pill, the marker carries it');
    });

    testWidgets('a summary line and thin section headers carry the counts', (tester) async {
      await base.pumpHost(tester, body: view(demoDiff), size: const Size(1000, 1800));
      final added = g('scene_sum_added', {'n': 3}).replaceAll(' ', ' ');
      final changed = g('scene_sum_changed', {'n': 4}).replaceAll(' ', ' ');
      final removed = g('scene_sum_removed', {'n': 1}).replaceAll(' ', ' ');
      expect(title(tester, 'scene-summary'), '$added · $changed · $removed');
      expect(find.text(g('scene_nodes')), findsOneWidget);
      expect(data(tester, 'scene-section:nodes'), '5');
      expect(data(tester, 'scene-section:resources'), '2');
      expect(data(tester, 'scene-section:connections'), '1');
    });

    testWidgets('nodes form a tree sorted by path: parents first, one indent per level, structure-only parents dimmed', (tester) async {
      await base.pumpHost(tester, body: view(demoDiff), size: const Size(1000, 1800));
      final order = [
        'scene-node:.',
        'scene-node:Boss',
        'scene-node:Enemy',
        'scene-parent:Player',
        'scene-node:Player/Coin',
        'scene-node:Player/Sprite2D',
      ];
      final ys = [for (final k in order) tester.getTopLeft(find.byKey(ValueKey(k))).dy];
      expect(ys, orderedEquals([...ys]..sort()), reason: 'sorted by path, parent before children');
      expect(ys.toSet().length, order.length);
      // the root is in the diff, so its children sit one level in and Player's children two
      double x(String k) => tester.getTopLeft(find.descendant(of: find.byKey(ValueKey(k)), matching: find.byType(GhIcon)).first).dx;
      expect(x('scene-node:Boss') - x('scene-node:.'), closeTo(14, 0.01));
      expect(x('scene-node:Player/Coin') - x('scene-parent:Player'), closeTo(14, 0.01));
      expect(title(tester, 'scene-parent-title:Player'), 'Player');
      expect(
        find.byKey(const ValueKey('scene-marker:Player')),
        findsNothing,
        reason: 'a parent kept for structure is not marked as changed',
      );
    });

    testWidgets('the marker says the state in words, as a tooltip and as the row label', (tester) async {
      final handle = tester.ensureSemantics();
      await base.pumpHost(tester, body: view(demoDiff), size: const Size(1000, 1800));
      expect(tip(tester, 'scene-marker:Player/Coin'), g('scene_added'));
      expect(tip(tester, 'scene-marker:Enemy'), g('scene_removed'));
      expect(tip(tester, 'scene-marker:Boss'), g('scene_renamed'));
      expect(tip(tester, 'scene-marker:Player/Sprite2D'), g('scene_changed'));
      expect(find.bySemanticsLabel(RegExp('^${g('scene_added')}: Coin')), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('^${g('scene_removed')}: Enemy')), findsOneWidget);
      handle.dispose();
    });

    testWidgets('a renamed node says what it was; a root shows its name', (tester) async {
      await base.pumpHost(tester, body: view(demoDiff), size: const Size(1000, 1800));
      expect(title(tester, 'scene-node-title:Boss'), contains(g('scene_was', {'path': 'Slime'})));
      expect(title(tester, 'scene-node-title:.'), startsWith('Level'));
      expect(data(tester, 'scene-prop:.:speed:new'), '120.0');
      expect(find.byKey(const ValueKey('scene-prop:.:speed:old')), findsNothing, reason: 'an added property has no old value');
    });

    testWidgets('property diffs are open for three or fewer changes, closed above, and the row toggles them', (tester) async {
      PropChange p(int i) => PropChange(key: 'k$i', old: 'a$i', new_: 'b$i');
      NodeChange node(String path, int n) =>
          NodeChange(path: path, name: path, type: 'Node2D', kind: NodeChangeKind.changed, props: [for (var i = 0; i < n; i++) p(i)]);
      await base.pumpHost(
        tester,
        body: view(SceneDiff(nodes: [node('Few', 3), node('Many', 4)], resources: [], connections: [])),
      );
      expect(find.byKey(const ValueKey('scene-prop:Few:k2')), findsOneWidget);
      expect(find.byKey(const ValueKey('scene-prop:Many:k0')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('scene-node-title:Many')));
      await base.settle(tester);
      expect(find.byKey(const ValueKey('scene-prop:Many:k3')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('scene-node-title:Few')));
      await base.settle(tester);
      expect(find.byKey(const ValueKey('scene-prop:Few:k0')), findsNothing);
    });

    testWidgets('a long property value ellipsizes and tapping it copies the full value', (tester) async {
      final copied = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copied.add((call.arguments as Map)['text'] as String);
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
      final diff = longNames();
      await base.pumpHost(tester, body: view(diff, width: 300));
      final path = diff.nodes.single.path;
      final key = ValueKey('scene-prop:$path:a_property_key_that_is_very_long:old');
      final text = tester.widget<Text>(find.byKey(key));
      expect(text.overflow, TextOverflow.ellipsis);
      expect(text.maxLines, 1);
      await tester.tap(find.byKey(key));
      await tester.pump();
      expect(copied, [diff.nodes.single.props.single.old]);
      await tester.pump(const Duration(seconds: 10));
    });

    testWidgets('a resource path is cut from the start so the file name stays; the kind drops to a second line when it does not fit', (
      tester,
    ) async {
      const path = 'res://addons/gut/gui/UserFileViewerWithALongName.gd';
      const diff = SceneDiff(
        nodes: [],
        resources: [ResChange(kind: ChangeKind.added, resKind: ResKind.ext, id: '1_a', type: 'Script', path: path, props: [])],
        connections: [],
      );
      final kind = '${g('scene_res_ext')}  ·  Script';
      await base.pumpHost(tester, body: view(diff, width: 460));
      expect(data(tester, 'scene-res-title:res0'), path);
      expect(
        tester.getTopLeft(find.text(kind)).dy,
        greaterThan(tester.getTopLeft(find.byKey(const ValueKey('scene-res-title:res0'))).dy),
        reason: 'too long for one line with the kind',
      );

      await base.pumpHost(tester, body: view(diff, width: 280));
      final cut = data(tester, 'scene-res-title:res0');
      expect(cut, endsWith('ALongName.gd'));
      expect(cut, endsWith('ALongName.gd'));
      expect(cut.length, lessThan(path.length));
      expect(tester.takeException(), isNull);

      const short = SceneDiff(
        nodes: [],
        resources: [ResChange(kind: ChangeKind.added, resKind: ResKind.ext, id: '1_a', type: 'Script', path: 'res://a.gd', props: [])],
        connections: [],
      );
      await base.pumpHost(tester, body: view(short, width: 460));
      expect(
        tester.getTopLeft(find.text(kind)).dy,
        closeTo(tester.getTopLeft(find.byKey(const ValueKey('scene-res-title:res0'))).dy, 3),
        reason: 'fits on one line',
      );
    });

    testWidgets('resources and connections are single dense rows', (tester) async {
      await base.pumpHost(tester, body: view(demoDiff), size: const Size(1000, 1800));
      expect(data(tester, 'scene-res-title:res1'), 'res://art/hero.png');
      expect(data(tester, 'scene-res-prop:res0:size:new'), 'Vector2(32, 64)');
      expect(title(tester, 'scene-conn-title:conn0'), 'body_entered   Player → _on_player_body_entered');
      expect(tip(tester, 'scene-marker:conn0'), g('scene_added'));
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

    testWidgets('code stays left to right in an RTL layout', (tester) async {
      await base.pumpHost(tester, body: view(demoDiff, direction: TextDirection.rtl));
      expect(data(tester, 'scene-prop:Player/Sprite2D:position:new'), 'Vector2(80, 96)');
      final directions = tester.widgetList<Directionality>(
        find.ancestor(of: find.byKey(const ValueKey('scene-prop:Player/Sprite2D:position:new')), matching: find.byType(Directionality)),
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
    expect(sceneNodeIcon('Window'), sceneNodeIcon('FileDialog'));
    expect(sceneNodeIcon('Button'), isNot(GhIcons.node));
    expect(sceneNodeIcon('Sprite2D'), sceneNodeIcon('TextureRect'));
    expect(sceneNodeIcon(null), isNot(sceneNodeIcon('Camera2D')));
  });
}
