import 'package:material_ui/material_ui.dart';

import '../design/design.dart';
import '../src/rust/api/types.dart';
import '../state/app_signals.dart';
import '../state/shell_signals.dart';
import '../ui/core/button.dart';
import '../ui/core/i18n.dart';
import '../ui/feedback/modal_shell.dart';
import 'git_actions.dart';

Future<void> showGitAccountsModal(
  BuildContext context, {
  required GitAuthState? auth,
  required Future<void> Function(String provider) onDisconnect,
}) => showGhModal<void>(
  context,
  (modal) => _GitAccountsModal(auth: auth, onDisconnect: onDisconnect, onClose: () => Navigator.of(modal).pop()),
);

class _GitAccountsModal extends StatefulWidget {
  const _GitAccountsModal({required this.auth, required this.onDisconnect, required this.onClose});

  final GitAuthState? auth;
  final Future<void> Function(String provider) onDisconnect;
  final VoidCallback onClose;

  @override
  State<_GitAccountsModal> createState() => _GitAccountsModalState();
}

class _GitAccountsModalState extends State<_GitAccountsModal> {
  late GitAuthState? _auth = widget.auth;
  String? _busy;

  Future<void> _disconnect(String provider) async {
    if (_busy != null) return;
    setState(() => _busy = provider);
    try {
      await widget.onDisconnect(provider);
    } catch (_) {
      if (mounted) setState(() => _busy = null);
      return;
    }
    if (!mounted) return;
    final auth = _auth;
    setState(() {
      _busy = null;
      if (auth != null) {
        _auth = GitAuthState(
          github: provider == 'github' ? null : auth.github,
          gitlab: provider == 'gitlab' ? null : auth.gitlab,
          pats: auth.pats,
        );
      }
    });
  }

  void _manage() {
    widget.onClose();
    AppSignals.emit(openSettingsCategorySignal, 'git');
  }

  Widget _account(GhTheme theme, String label, String username, String provider) => Container(
    padding: EdgeInsets.symmetric(horizontal: theme.space(2.5), vertical: theme.space(2)),
    decoration: BoxDecoration(
      color: theme.base.withValues(alpha: 0.4),
      borderRadius: BorderRadius.circular(theme.radiusItem),
      border: Border.all(color: theme.line.withValues(alpha: 0.6)),
    ),
    child: Row(
      spacing: theme.space(2),
      children: [
        Container(
          width: theme.space(7),
          height: theme.space(7),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: theme.mint.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(theme.radiusItem),
            border: Border.all(color: theme.mint.withValues(alpha: 0.3)),
          ),
          child: GhIcon(GhIcons.gitBranch, size: theme.space(3.5), color: theme.mintText),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: theme.text(size: GhTextSize.xs, weight: GhWeight.medium, color: theme.ink),
              ),
              Text(
                '@$username',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.text(size: GhTextSize.x3s, mono: true, color: theme.muted),
              ),
            ],
          ),
        ),
        GhButton(
          onPressed: _busy != null ? null : () => _disconnect(provider),
          label: ghTr('git_disconnect'),
          size: GhTextSize.x3s,
          paddingX: 2,
          paddingY: 1,
        ),
      ],
    ),
  );

  Widget _pat(GhTheme theme, GitPatInfo pat) => Container(
    padding: EdgeInsets.symmetric(horizontal: theme.space(2), vertical: theme.space(1.5)),
    decoration: BoxDecoration(
      color: theme.mint.withValues(alpha: 0.05),
      borderRadius: BorderRadius.circular(theme.radiusItem),
      border: Border.all(color: theme.mint.withValues(alpha: 0.2)),
    ),
    child: Row(
      spacing: theme.space(1.5),
      children: [
        GhIcon(GhIcons.check, size: theme.space(3), color: theme.mintText),
        Expanded(
          child: Text(
            pat.host,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.text(size: GhTextSize.x3s, mono: true, color: theme.muted),
          ),
        ),
        Text(
          '@${pat.username}',
          style: theme.text(size: GhTextSize.x3s, color: theme.mutedText(0.6)),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final theme = GhTheme.of(context);
    final auth = _auth;
    final pats = auth?.pats ?? const <GitPatInfo>[];
    final empty = auth?.github == null && auth?.gitlab == null && pats.isEmpty;
    return GhModalShell(
      icon: GhIcon(GhIcons.user, size: theme.space(5), color: theme.accent),
      title: gitTr('auth_connected_accounts'),
      maxWidth: GhModalWidth.md,
      onClose: widget.onClose,
      child: Padding(
        padding: EdgeInsets.fromLTRB(theme.space(6), 0, theme.space(6), theme.space(6)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: theme.space(4),
          children: [
            if (empty)
              Text(
                gitTr('auth_connect_hint'),
                style: theme.text(size: GhTextSize.sm, color: theme.mutedText(0.6), lineHeight: 1.625),
              )
            else
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: theme.space(2),
                children: [
                  if (auth?.github case final account?) _account(theme, 'GitHub', account.username, 'github'),
                  if (auth?.gitlab case final account?) _account(theme, 'GitLab', account.username, 'gitlab'),
                  for (final pat in pats) _pat(theme, pat),
                ],
              ),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: GhButton(
                key: const ValueKey('git-accounts-manage'),
                onPressed: _manage,
                label: gitTr('auth_manage_in_settings'),
                size: GhTextSize.x3s,
                paddingX: 2,
                paddingY: 1,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
