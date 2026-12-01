import 'package:material_ui/material_ui.dart';

import '../design/design.dart';
import '../src/rust/api/types.dart';
import '../ui/controls/checkbox.dart';
import '../ui/core/button.dart';
import '../ui/core/i18n.dart';
import '../ui/feedback/modal_shell.dart';
import '../ui/feedback/toast.dart';
import 'git_actions.dart';
import 'git_controller.dart';
import 'git_identity_modal.dart';

/// Whether a rebase would run over uncommitted work: a tracked file has changes. Untracked and ignored files never block it.
bool hasTrackedChanges(List<GitChangedFile> files) => files.any((f) => !f.status.contains('?') && !f.status.contains('!'));

/// Asks how the current branch should be rebased onto [onto]. Returns whether to auto-stash, or null when cancelled.
Future<bool?> showGitRebaseDialog(BuildContext context, {required String onto, required String current, required bool dirty}) =>
    showGhModal<bool>(
      context,
      (modal) => GitRebaseDialog(onto: onto, current: current, dirty: dirty, onClose: (autostash) => Navigator.of(modal).pop(autostash)),
    );

/// The message for a rebase that reported conflicts. Mid-rebase they are the commit that stopped it (the banner takes over); with
/// no rebase left they come from putting the auto-stash back, which git keeps.
String gitRebaseConflictText(GitRepoController git, MergeResult done) => git.operation == OperationState.rebasing
    ? gitTr('rebase_conflicts_found', args: {'count': done.conflicts.length})
    : gitTr('rebase_stash_conflict', args: {'count': done.conflicts.length});

/// The branch row's "Rebase onto…" flow: confirm (with the auto-stash choice), rebase, and say what happened. Conflicts are
/// not handled here: the repository is left rebasing and the banner takes over.
Future<void> gitRebaseOnto(BuildContext context, GitRepoController git, String onto) async {
  if (git.busy != null || git.merging || git.detached) return;
  final current = git.currentBranchName;
  // The branch popup closes itself before this runs, which unmounts the row that called it: keep to the navigator's context.
  final stable = Navigator.of(context, rootNavigator: true).context;
  final autostash = await showGitRebaseDialog(stable, onto: onto, current: current, dirty: hasTrackedChanges(git.files));
  if (autostash == null || !stable.mounted) return;
  if (!await gitEnsureIdentity(stable, git)) return;
  MergeResult? result;
  final ok = await gitAct(() async => result = await git.rebase(onto, autostash: autostash));
  final done = result;
  if (!ok || done == null) return;
  final args = {'branch': current, 'onto': onto};
  switch (done.state) {
    case MergeState.upToDate:
      ghToasts.pushToast(GhToastType.info, gitTr('rebase_up_to_date', args: args));
    case MergeState.conflicts:
      ghToasts.pushToast(GhToastType.error, gitRebaseConflictText(git, done));
    case MergeState.stopped:
      ghToasts.pushToast(GhToastType.error, gitTr('rebase_stopped'));
    case MergeState.clean:
      ghToasts.pushToast(GhToastType.success, gitTr('rebased_ok', args: args));
  }
}

class GitRebaseDialog extends StatefulWidget {
  const GitRebaseDialog({super.key, required this.onto, required this.current, required this.dirty, required this.onClose});

  final String onto;
  final String current;

  /// Tracked files have uncommitted changes, so the rebase is only offered with auto-stash.
  final bool dirty;
  final ValueChanged<bool?> onClose;

  @override
  State<GitRebaseDialog> createState() => _GitRebaseDialogState();
}

class _GitRebaseDialogState extends State<GitRebaseDialog> {
  bool _autostash = false;

  @override
  Widget build(BuildContext context) {
    final theme = GhTheme.of(context);
    final args = {'branch': widget.onto, 'current': widget.current};
    final blocked = widget.dirty && !_autostash;
    return GhModalShell(
      icon: GhIcon(GhIcons.gitBranch, size: theme.space(5), color: theme.accent),
      title: gitTr('rebase_dialog_title', args: args),
      maxWidth: GhModalWidth.md,
      onClose: () => widget.onClose(null),
      footer: [
        const Spacer(),
        GhButton(onPressed: () => widget.onClose(null), label: ghTr('cancel')),
        GhButton(
          key: const ValueKey('git-rebase-confirm'),
          onPressed: blocked ? null : () => widget.onClose(_autostash),
          label: gitTr('rebase_confirm'),
          variant: GhButtonVariant.primary,
          paddingX: 4,
        ),
      ],
      child: Padding(
        padding: EdgeInsets.fromLTRB(theme.space(6), 0, theme.space(6), theme.space(4)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: theme.space(3),
          children: [
            Text(
              gitTr('rebase_dialog_desc', args: args),
              style: theme.text(size: GhTextSize.xs, color: theme.muted, lineHeight: 1.625),
            ),
            if (widget.dirty)
              Container(
                key: const ValueKey('git-rebase-dirty'),
                padding: EdgeInsets.symmetric(horizontal: theme.space(3), vertical: theme.space(2)),
                decoration: BoxDecoration(
                  color: theme.amber.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(theme.radiusItem),
                  border: Border.all(color: theme.amber.withValues(alpha: 0.25)),
                ),
                child: Text(
                  gitTr('rebase_dirty'),
                  style: theme.text(size: GhTextSize.x2s, color: theme.amberText, lineHeight: 1.5),
                ),
              ),
            GhCheckbox(
              key: const ValueKey('git-rebase-autostash'),
              checked: _autostash,
              label: gitTr('rebase_autostash'),
              onChanged: (value) => setState(() => _autostash = value),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: theme.space(0.25),
                children: [
                  Text(
                    gitTr('rebase_autostash'),
                    style: theme.text(size: GhTextSize.xs, weight: GhWeight.medium, color: theme.ink),
                  ),
                  Text(
                    gitTr('rebase_autostash_desc'),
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
}
