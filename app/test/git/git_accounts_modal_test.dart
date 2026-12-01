import 'package:flutter_test/flutter_test.dart';
import 'package:godothub/git/git_accounts_modal.dart';
import 'package:godothub/src/ui_prefs.dart';
import 'package:godothub/state/app_signals.dart';
import 'package:godothub/state/shell_signals.dart';
import 'package:godothub/ui/core/i18n.dart';

import '../projects/project_actions_test.dart' as base;
import '../support/fake_rust.dart';
import '../ui/i18n_setup.dart';

void main() {
  setUpAll(() async {
    await base.loadFont('Inter', ['assets/fonts/inter-latin.ttf']);
    await base.loadFont('MapleMono', ['assets/fonts/maple-mono-nf-400.ttf', 'assets/fonts/maple-mono-nf-500.ttf']);
  });
  setUp(setUpTestI18n);
  setUp(() {
    base.rust = installFakeRust();
    UiPrefsStore.instance = UiPrefsStore(MemoryUiPrefsBackend());
  });

  testWidgets("'Manage in Settings' closes the modal and opens the git settings category", (tester) async {
    final details = <Object?>[];
    final sub = AppSignals.on(openSettingsCategorySignal).listen((s) => details.add(s.detail));
    addTearDown(sub.cancel);
    final host = await base.pumpHost(tester);
    showGitAccountsModal(host, auth: null, onDisconnect: (_) async {}).ignore();
    await base.settle(tester);
    expect(find.text(ghTr('git:auth_connected_accounts').toUpperCase()), findsOneWidget);
    await tester.tap(find.text(ghTr('git:auth_manage_in_settings')));
    await base.settle(tester);
    expect(details, ['git']);
    expect(find.text(ghTr('git:auth_connected_accounts').toUpperCase()), findsNothing);
  });
}
