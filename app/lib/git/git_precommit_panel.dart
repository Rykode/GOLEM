import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../design/design.dart';
import '../ui/core/button.dart';
import '../ui/feedback/toast.dart';
import '../ui/reusables/modal_kit.dart';
import '../src/rust/api/types.dart';
import 'git_actions.dart';
import 'git_precommit_runner.dart';

/// The pre-commit check as the commit bar shows it: a progress row while it runs, the output panel when it fails.
class GitPrecommitStatus extends StatelessWidget {
  const GitPrecommitStatus({super.key, required this.runner});

  final GitPrecommitRunner runner;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: runner,
    builder: (context, _) {
      if (runner.running) return _Running(onCancel: runner.cancel);
      final result = runner.result;
      if (runner.failed && result != null) {
        return GitPrecommitPanel(result: result, onCommitAnyway: runner.commitAnyway, onClose: runner.close);
      }
      return const SizedBox.shrink();
    },
  );
}

class _Running extends StatelessWidget {
  const _Running({required this.onCancel});

  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final theme = GhTheme.of(context);
    return Row(
      key: const ValueKey('git-precommit-running'),
      spacing: theme.space(2),
      children: [
        GhSpinnerIcon(size: 3.5, color: theme.mutedText(0.8)),
        Expanded(
          child: Text(
            gitTr('precommit_running'),
            style: theme.text(size: GhTextSize.xs, color: theme.mutedText(0.9)),
          ),
        ),
        GhButton(
          key: const ValueKey('git-precommit-cancel'),
          onPressed: onCancel,
          label: gitTr('precommit_cancel'),
          variant: GhButtonVariant.outline,
          size: GhTextSize.x2s,
        ),
      ],
    );
  }
}

/// A failed check: why it stopped, the last lines it printed, and the choice to commit anyway.
class GitPrecommitPanel extends StatelessWidget {
  const GitPrecommitPanel({super.key, required this.result, required this.onCommitAnyway, required this.onClose});

  final PrecommitResult result;
  final VoidCallback onCommitAnyway;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final theme = GhTheme.of(context);
    final notRun = !result.timedOut && result.exitCode == null && result.error.isNotEmpty;
    final output = result.outputTail.trimRight();
    return Container(
      key: const ValueKey('git-precommit-panel'),
      padding: EdgeInsets.all(theme.space(2.5)),
      decoration: BoxDecoration(
        color: theme.dangerText.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(theme.radiusItem),
        border: Border.all(color: theme.dangerText.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: theme.space(2),
        children: [
          Row(
            spacing: theme.space(2),
            children: [
              GhIcon(GhIcons.alertTriangle, size: theme.space(3.5), color: theme.dangerText),
              Expanded(
                child: Text(
                  notRun ? gitTr('precommit_not_run') : gitTr('precommit_failed'),
                  style: theme.text(size: GhTextSize.xs, weight: GhWeight.semibold, color: theme.dangerText),
                ),
              ),
              if (output.isNotEmpty)
                GhIconButton(
                  key: const ValueKey('git-precommit-copy'),
                  icon: GhIcons.copy,
                  tooltip: gitTr('precommit_copy'),
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: output)).ignore();
                    ghToasts.pushToast(GhToastType.success, gitTr('precommit_copied'));
                  },
                ),
            ],
          ),
          if (result.timedOut)
            Text(
              gitTr('precommit_timed_out', args: {'seconds': '$gitPrecommitTimeoutSecs'}),
              key: const ValueKey('git-precommit-timeout-note'),
              style: theme.text(size: GhTextSize.x2s, color: theme.mutedText(0.9)),
            )
          else if (result.exitCode != null)
            Text(
              gitTr('precommit_exit_code', args: {'code': '${result.exitCode}'}),
              key: const ValueKey('git-precommit-exit-code'),
              style: theme.text(size: GhTextSize.x2s, mono: true, color: theme.mutedText(0.9)),
            ),
          if (result.error.isNotEmpty && !result.timedOut)
            Directionality(
              textDirection: TextDirection.ltr,
              child: Text(
                result.error,
                key: const ValueKey('git-precommit-error'),
                textAlign: TextAlign.left,
                style: theme.text(size: GhTextSize.x2s, mono: true, color: theme.ink),
              ),
            ),
          if (output.isNotEmpty)
            Container(
              constraints: BoxConstraints(maxHeight: theme.space(40)),
              padding: EdgeInsets.all(theme.space(2)),
              decoration: BoxDecoration(color: theme.base.withValues(alpha: 0.6), borderRadius: BorderRadius.circular(theme.radiusItem)),
              child: SingleChildScrollView(
                reverse: true,
                // Command output is code and log text: always left to right, whatever the app language.
                child: Directionality(
                  textDirection: TextDirection.ltr,
                  child: SelectableText(
                    output,
                    key: const ValueKey('git-precommit-output'),
                    textAlign: TextAlign.left,
                    style: theme.text(size: GhTextSize.x2s, mono: true, color: theme.ink),
                  ),
                ),
              ),
            )
          else if (!notRun)
            Text(
              gitTr('precommit_no_output'),
              style: theme.text(size: GhTextSize.x2s, color: theme.mutedText(0.7)),
            ),
          Row(
            spacing: theme.space(2),
            children: [
              Expanded(
                child: GhButton(
                  key: const ValueKey('git-precommit-anyway'),
                  onPressed: onCommitAnyway,
                  label: gitTr('precommit_commit_anyway'),
                  variant: GhButtonVariant.danger,
                  size: GhTextSize.xs,
                  expand: true,
                ),
              ),
              Expanded(
                child: GhButton(
                  key: const ValueKey('git-precommit-close'),
                  onPressed: onClose,
                  label: gitTr('precommit_close'),
                  variant: GhButtonVariant.outline,
                  size: GhTextSize.xs,
                  expand: true,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
