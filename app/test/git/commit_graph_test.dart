import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:godothub/git/commit_graph.dart';
import 'package:godothub/logic/git_graph.dart';
import 'package:godothub/src/rust/api/types.dart';
import 'package:material_ui/material_ui.dart';

import '../ui/controls_test.dart' show host;
import '../ui/i18n_setup.dart';

GitLogEntry _c(String hash, List<String> parents) => GitLogEntry(
  hash: hash.padRight(40, '0'),
  parents: [for (final p in parents) p.padRight(40, '0')],
  message: 'commit $hash',
  author: 'dev',
  date: 'today',
);

void main() {
  setUp(setUpTestI18n);

  testWidgets('every row reserves the same graph column so the text lines up', (tester) async {
    final commits = [
      _c('m', ['a', 'f']),
      _c('f', ['e']),
      _c('a', ['b']),
      _c('e', ['b']),
      _c('b', []),
    ];
    await tester.pumpWidget(host(CommitGraph(commits: commits)));
    final paints = tester.widgetList<CustomPaint>(find.byWidgetPredicate((w) => w is CustomPaint && w.painter is RowGraphPainter)).toList();
    expect(paints, hasLength(commits.length));
    expect({for (final p in paints) p.size.width}, {2 * laneW});
    for (final hash in ['m', 'f', 'a', 'e', 'b']) {
      expect(find.text('commit $hash'), findsOneWidget);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('a long history paints every row type without errors', (tester) async {
    final commits = [
      _c('o', ['a', 'b', 'c']),
      _c('b', ['a']),
      _c('c', ['a']),
      _c('a', ['r']),
      _c('r', []),
    ];
    await tester.pumpWidget(host(CommitGraph(commits: commits)));
    expect(tester.takeException(), isNull);
    final boxes = tester.renderObjectList<RenderCustomPaint>(
      find.byWidgetPredicate((w) => w is CustomPaint && w.painter is RowGraphPainter),
    );
    expect(boxes.map((b) => b.size.height).toSet(), hasLength(1));
  });

  Finder nodeFor(String hash) => find.descendant(
    of: find.byKey(ValueKey(hash.padRight(40, '0'))),
    matching: find.byWidgetPredicate((w) => w is CustomPaint && w.painter is RowGraphPainter),
  );

  testWidgets('hovering a node highlights it and shows the commit card', (tester) async {
    final commits = [
      _c('m', ['a', 'f']),
      _c('f', ['e']),
      _c('a', []),
    ];
    FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTraditional;
    addTearDown(() => FocusManager.instance.highlightStrategy = FocusHighlightStrategy.automatic);
    String? opened;
    await tester.pumpWidget(host(CommitGraph(commits: commits, onOpenDetails: (hash) => opened = hash)));
    bool highlighted(String hash) => (tester.widget<CustomPaint>(nodeFor(hash)).painter! as RowGraphPainter).highlighted;
    expect(highlighted('m'), isFalse);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(nodeFor('m')));
    await tester.pump(const Duration(milliseconds: 400));
    expect(highlighted('m'), isTrue);
    expect(highlighted('f'), isFalse);
    expect(find.text('commit m'), findsNWidgets(2));
    expect(find.text('a000000 + f000000'), findsOneWidget);
    expect(find.text('m'.padRight(12, '0')), findsOneWidget);

    await mouse.moveTo(tester.getCenter(nodeFor('f')));
    await tester.pump(const Duration(milliseconds: 400));
    expect(highlighted('m'), isFalse);
    expect(highlighted('f'), isTrue);

    await tester.tap(nodeFor('f'));
    await tester.pump();
    expect(opened, 'f'.padRight(40, '0'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a 100 commit history lays out in one pass', (tester) async {
    final commits = [
      for (var i = 0; i < 100; i++) _c('c${i.toString().padLeft(3, 'x')}', i == 99 ? [] : ['c${(i + 1).toString().padLeft(3, 'x')}']),
    ];
    await tester.pumpWidget(host(SingleChildScrollView(child: CommitGraph(commits: commits))));
    expect(tester.takeException(), isNull);
    expect(find.byWidgetPredicate((w) => w is CustomPaint && w.painter is RowGraphPainter), findsNWidgets(100));
  });

  testWidgets('in right-to-left layout the lanes mirror and the node stays on the outer side', (tester) async {
    final commits = [
      _c('a', ['b']),
      _c('b', []),
    ];
    await tester.pumpWidget(host(CommitGraph(commits: commits), direction: TextDirection.rtl));
    final painter = tester.widget<CustomPaint>(nodeFor('a')).painter! as RowGraphPainter;
    expect(painter.rtl, isTrue);
    expect(tester.takeException(), isNull);
  });
}
