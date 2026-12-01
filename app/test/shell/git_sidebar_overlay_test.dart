import 'package:flutter_test/flutter_test.dart';
import 'package:godothub/git/git_sidebar.dart';
import 'package:godothub/shell/git_sidebar_overlay.dart';
import 'package:godothub/src/ui_prefs.dart';

import '../projects/project_actions_test.dart' as base;
import '../support/fake_git.dart';
import '../support/fake_rust.dart';
import '../ui/i18n_setup.dart';

void main() {
  setUp(setUpTestI18n);
  setUp(() {
    final rust = installFakeRust();
    FakeGitRepo().install(rust);
    UiPrefsStore.instance = UiPrefsStore(MemoryUiPrefsBackend());
  });
  testWidgets('tapping empty areas inside the sidebar does not close it', (tester) async {
    var closed = 0;
    var sidebarClosed = 0;
    await base.pumpHost(
      tester,
      body: GitSidebarOverlay(
        target: GitSidebarTarget(project: base.demo),
        initialWidth: 360,
        fixedKnob: false,
        onClose: () => closed++,
        onWidthCommitted: (_) {},
        builder: (context, target, layout) =>
            GitSidebar(layout: layout, project: target.project, onClose: () => sidebarClosed++, onRefresh: () {}),
      ),
    );
    await base.settle(tester);
    final size = tester.view.physicalSize;
    final right = size.width;
    for (final dy in [150.0, 300.0, 500.0, 700.0, 900.0, 980.0]) {
      for (final dx in [right - 20, right - 100, right - 180, right - 330]) {
        final g = await tester.startGesture(Offset(dx, dy));
        await g.up();
        await tester.pump(const Duration(milliseconds: 50));
        expect(closed, 0, reason: 'overlay closed after tap at ($dx, $dy)');
        expect(sidebarClosed, 0, reason: 'sidebar close fired at ($dx, $dy)');
      }
    }
  });

  testWidgets('tapping the backdrop outside the sidebar still closes it', (tester) async {
    var closed = 0;
    await base.pumpHost(
      tester,
      body: GitSidebarOverlay(
        target: GitSidebarTarget(project: base.demo),
        initialWidth: 360,
        fixedKnob: false,
        onClose: () => closed++,
        onWidthCommitted: (_) {},
        builder: (context, target, layout) => GitSidebar(layout: layout, project: target.project, onClose: () {}, onRefresh: () {}),
      ),
    );
    await base.settle(tester);
    final tap = await tester.startGesture(const Offset(200, 500));
    await tap.up();
    await tester.pump(const Duration(milliseconds: 50));
    expect(closed, 1);
  });
}
