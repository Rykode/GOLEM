import 'package:material_ui/material_ui.dart';

import '../design/design.dart';
import '../src/rust/api/types.dart';
import '../ui/core/button.dart';
import '../ui/core/i18n.dart';
import '../ui/core/interaction.dart';
import '../ui/feedback/modal_shell.dart';
import '../ui/feedback/toast.dart';
import 'git_actions.dart';
import 'git_controller.dart';
import 'git_identity_modal.dart';

/// Asks how [branch] should be merged into [current]. Returns the chosen strategy, or null when cancelled.
Future<MergeStrategy?> showGitMergeDialog(BuildContext context, {required String branch, required String current}) =>
    showGhModal<MergeStrategy>(
      context,
      (modal) => GitMergeDialog(branch: branch, current: current, onClose: (strategy) => Navigator.of(modal).pop(strategy)),
    );

/// The branch row's "Merge into current" flow: pick a strategy, merge, and say what happened. Conflicts are not
/// handled here: the repository is left merging and the merge banner takes over.
Future<void> gitMergeInto(BuildContext context, GitRepoController git, String branch) async {
  if (git.busy != null || git.merging || git.detached) return;
  final current = git.currentBranchName;
  // The branch popup closes itself before this runs, which unmounts the row that called it: keep to the navigator's context.
  final stable = Navigator.of(context, rootNavigator: true).context;
  final strategy = await showGitMergeDialog(stable, branch: branch, current: current);
  if (strategy == null || !stable.mounted) return;
  // A squash stages only; every other merge may need to write a merge commit.
  if (strategy != MergeStrategy.squash && !await gitEnsureIdentity(stable, git)) return;
  MergeResult? result;
  final ok = await gitAct(() async => result = await git.merge(branch, strategy));
  final done = result;
  if (!ok || done == null) return;
  final args = {'branch': branch};
  switch (done.state) {
    case MergeState.upToDate:
      ghToasts.pushToast(GhToastType.info, gitTr('merge_up_to_date'));
    case MergeState.conflicts:
      final count = done.conflicts.length;
      ghToasts.pushToast(
        GhToastType.error,
        strategy == MergeStrategy.squash
            ? gitTr('merge_squash_conflicts', args: {'count': count})
            : gitTr('merge_conflicts_found', args: {'count': count}),
      );
    case MergeState.stopped:
      ghToasts.pushToast(GhToastType.error, gitTr('merge_stopped'));
    case MergeState.clean:
      ghToasts.pushToast(
        GhToastType.success,
        strategy == MergeStrategy.squash ? gitTr('merge_squash_staged', args: args) : gitTr('merged_ok', args: args),
      );
  }
}

class GitMergeDialog extends StatefulWidget {
  const GitMergeDialog({super.key, required this.branch, required this.current, required this.onClose});

  final String branch;
  final String current;
  final ValueChanged<MergeStrategy?> onClose;

  @override
  State<GitMergeDialog> createState() => _GitMergeDialogState();
}

class _GitMergeDialogState extends State<GitMergeDialog> {
  MergeStrategy _strategy = MergeStrategy.ff;

  Widget _option(GhTheme theme, MergeStrategy value, String title, String description) {
    final selected = _strategy == value;
    return GhPressable(
      key: ValueKey('git-merge-strategy-${value.name}'),
      onPressed: () => setState(() => _strategy = value),
      selected: selected,
      semanticLabel: title,
      borderRadius: BorderRadius.circular(theme.radiusItem),
      builder: (context, states) => GhAnimatedBox(
        color: selected ? theme.accent.withValues(alpha: 0.1) : (states.highlighted ? theme.raised : theme.base.withValues(alpha: 0.4)),
        borderRadius: BorderRadius.circular(theme.radiusItem),
        border: Border.all(color: selected ? theme.accent.withValues(alpha: 0.6) : theme.line.withValues(alpha: 0.6)),
        padding: EdgeInsets.symmetric(horizontal: theme.space(3), vertical: theme.space(2)),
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
                spacing: theme.space(0.25),
                children: [
                  Text(
                    title,
                    style: theme.text(size: GhTextSize.xs, weight: GhWeight.medium, color: theme.ink),
                  ),
                  Text(
                    description,
                    style: theme.text(size: GhTextSize.x2s, color: theme.mutedText(0.7), lineHeight: 1.5),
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
    final args = {'branch': widget.branch, 'current': widget.current};
    return GhModalShell(
      icon: GhIcon(GhIcons.gitBranch, size: theme.space(5), color: theme.accent),
      title: gitTr('merge_dialog_title', args: args),
      maxWidth: GhModalWidth.md,
      onClose: () => widget.onClose(null),
      footer: [
        const Spacer(),
        GhButton(onPressed: () => widget.onClose(null), label: ghTr('cancel')),
        GhButton(
          key: const ValueKey('git-merge-confirm'),
          onPressed: () => widget.onClose(_strategy),
          label: gitTr('merge_confirm'),
          variant: GhButtonVariant.primary,
          paddingX: 4,
        ),
      ],
      child: Padding(
        padding: EdgeInsets.fromLTRB(theme.space(6), 0, theme.space(6), theme.space(4)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: theme.space(2),
          children: [
            Text(
              gitTr('merge_dialog_desc', args: args),
              style: theme.text(size: GhTextSize.xs, color: theme.muted, lineHeight: 1.625),
            ),
            _option(theme, MergeStrategy.ff, gitTr('merge_strategy_ff'), gitTr('merge_strategy_ff_desc', args: args)),
            _option(theme, MergeStrategy.noFf, gitTr('merge_strategy_no_ff'), gitTr('merge_strategy_no_ff_desc', args: args)),
            _option(theme, MergeStrategy.squash, gitTr('merge_strategy_squash'), gitTr('merge_strategy_squash_desc', args: args)),
          ],
        ),
      ),
    );
  }
}
