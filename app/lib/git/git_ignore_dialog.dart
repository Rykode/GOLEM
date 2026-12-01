import 'package:material_ui/material_ui.dart';

import '../design/design.dart';
import '../logic/git_ignore_patterns.dart';
import '../src/rust/api/types.dart';
import '../ui/core/button.dart';
import '../ui/core/i18n.dart';
import '../ui/core/interaction.dart';
import '../ui/feedback/modal_shell.dart';
import '../ui/feedback/toast.dart';
import 'git_actions.dart';
import 'git_controller.dart';

typedef GitIgnoreAnswer = ({String pattern, IgnoreScope scope});

/// Asks what to ignore for [path]. Returns the pattern and where to write it, or null when cancelled.
Future<GitIgnoreAnswer?> showGitIgnoreDialog(BuildContext context, {required String path}) =>
    showGhModal<GitIgnoreAnswer>(context, (modal) => GitIgnoreDialog(path: path, onClose: (answer) => Navigator.of(modal).pop(answer)));

/// The file row's "Ignore…" flow: choose file, folder or extension, then add it to the ignore list and say so.
Future<void> gitIgnorePath(BuildContext context, GitRepoController git, String path) async {
  if (git.busy != null) return;
  final answer = await showGitIgnoreDialog(context, path: path);
  if (answer == null) return;
  IgnoreResult? result;
  final ok = await gitAct(() async => result = await git.ignore(answer.pattern, answer.scope));
  final done = result;
  if (!ok || done == null) return;
  final args = {'pattern': done.pattern};
  ghToasts.pushToast(GhToastType.success, done.added ? gitTr('ignore_added', args: args) : gitTr('ignore_already', args: args));
}

class GitIgnoreDialog extends StatefulWidget {
  const GitIgnoreDialog({super.key, required this.path, required this.onClose});

  final String path;
  final ValueChanged<GitIgnoreAnswer?> onClose;

  @override
  State<GitIgnoreDialog> createState() => _GitIgnoreDialogState();
}

class _GitIgnoreDialogState extends State<GitIgnoreDialog> {
  IgnoreScope _scope = IgnoreScope.repo;
  GitIgnoreKind? _kind;

  List<GitIgnoreChoice> get _choices => gitIgnoreChoices(widget.path, global: _scope == IgnoreScope.global);

  GitIgnoreChoice? get _selected {
    final choices = _choices;
    if (choices.isEmpty) return null;
    return choices.firstWhere((c) => c.kind == _kind, orElse: () => choices.first);
  }

  String _title(GitIgnoreKind kind) => switch (kind) {
    GitIgnoreKind.file => gitTr('ignore_this_file'),
    GitIgnoreKind.folder => gitTr('ignore_this_folder'),
    GitIgnoreKind.extension => gitTr('ignore_this_extension', args: {'ext': '.${gitIgnoreExtension(widget.path) ?? ''}'}),
  };

  Widget _card(
    GhTheme theme, {
    required Key key,
    required bool selected,
    required String title,
    required String? detail,
    required VoidCallback onTap,
  }) {
    return GhPressable(
      key: key,
      onPressed: onTap,
      selected: selected,
      semanticLabel: title,
      borderRadius: BorderRadius.circular(theme.radiusItem),
      builder: (context, states) => GhAnimatedBox(
        color: selected ? theme.accent.withValues(alpha: 0.1) : (states.highlighted ? theme.raised : theme.base.withValues(alpha: 0.4)),
        borderRadius: BorderRadius.circular(theme.radiusItem),
        border: Border.all(color: selected ? theme.accent.withValues(alpha: 0.6) : theme.line.withValues(alpha: 0.6)),
        padding: EdgeInsets.symmetric(horizontal: theme.space(3), vertical: theme.space(2.5)),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: theme.space(2.5),
          children: [
            Padding(
              padding: EdgeInsets.only(top: theme.space(0.5)),
              child: GhIcon(GhIcons.check, size: theme.space(3.5), color: selected ? theme.accent : theme.muted.withValues(alpha: 0.2)),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: theme.space(0.5),
                children: [
                  Text(
                    title,
                    style: theme.text(size: GhTextSize.xs, weight: GhWeight.medium, color: theme.ink),
                  ),
                  if (detail != null)
                    Text(
                      detail,
                      style: theme.text(size: GhTextSize.x2s, mono: true, color: theme.mutedText(0.7), lineHeight: 1.5),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = GhTheme.of(context);
    final selected = _selected;
    final name = widget.path.split('/').where((s) => s.isNotEmpty).lastOrNull ?? widget.path;
    return GhModalShell(
      icon: GhIcon(GhIcons.eyeSlash, size: theme.space(5), color: theme.accent),
      title: gitTr('ignore_title', args: {'name': name}),
      maxWidth: GhModalWidth.md,
      onClose: () => widget.onClose(null),
      footer: [
        const Spacer(),
        GhButton(onPressed: () => widget.onClose(null), label: ghTr('cancel')),
        GhButton(
          key: const ValueKey('git-ignore-confirm'),
          onPressed: selected == null ? null : () => widget.onClose((pattern: selected.pattern, scope: _scope)),
          label: gitTr('ignore_confirm'),
          variant: GhButtonVariant.primary,
          paddingX: 4,
        ),
      ],
      child: Padding(
        padding: EdgeInsets.fromLTRB(theme.space(6), 0, theme.space(6), theme.space(6)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: theme.space(2.5),
          children: [
            Text(
              gitTr('ignore_desc'),
              style: theme.text(size: GhTextSize.xs, color: theme.muted, lineHeight: 1.625),
            ),
            for (final choice in _choices)
              _card(
                theme,
                key: ValueKey('git-ignore-kind-${choice.kind.name}'),
                selected: selected?.kind == choice.kind,
                title: _title(choice.kind),
                detail: choice.pattern,
                onTap: () => setState(() => _kind = choice.kind),
              ),
            Padding(
              padding: EdgeInsets.only(top: theme.space(1)),
              child: Row(
                spacing: theme.space(2),
                children: [
                  Expanded(
                    child: _card(
                      theme,
                      key: const ValueKey('git-ignore-scope-repo'),
                      selected: _scope == IgnoreScope.repo,
                      title: gitTr('ignore_scope_repo'),
                      detail: null,
                      onTap: () => setState(() => _scope = IgnoreScope.repo),
                    ),
                  ),
                  Expanded(
                    child: _card(
                      theme,
                      key: const ValueKey('git-ignore-scope-global'),
                      selected: _scope == IgnoreScope.global,
                      title: gitTr('ignore_scope_global'),
                      detail: null,
                      onTap: () => setState(() => _scope = IgnoreScope.global),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
