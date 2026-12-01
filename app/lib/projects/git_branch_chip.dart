import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../design/design.dart';
import '../logic/git_chip_state.dart';
import '../src/rust/api/types.dart';
import '../ui/core/i18n.dart';
import '../ui/core/interaction.dart';

/// [inline] is the compact chip in a project card row, [button] the larger one on grid and kanban tiles.
enum GitBranchChipStyle { inline, button }

/// The branch chip on project cards and tiles, coloured by what needs doing next.
class GitBranchChip extends StatelessWidget {
  const GitBranchChip({super.key, required this.status, required this.style, this.onPressed, this.disabledOpacity = 0.4, this.icon});

  final GitStatus status;
  final GitBranchChipStyle style;
  final VoidCallback? onPressed;
  final double? disabledOpacity;

  /// Builds the branch icon in the given colour, for hosts that animate it.
  final Widget Function(Color color)? icon;

  GitChipState get state => gitChipState(status);

  @override
  Widget build(BuildContext context) {
    final theme = GhTheme.of(context);
    final tr = context.tr.common;
    final inline = style == GitBranchChipStyle.inline;
    final state = this.state;
    final counts = gitChipCounts(status);
    final branch = status.branch ?? '';
    final radius = BorderRadius.circular(theme.radiusMd);
    final tone = switch (state) {
      GitChipState.clean => null,
      GitChipState.uncommitted => theme.amber,
      GitChipState.ahead => theme.accent,
      GitChipState.behind => theme.mint,
      GitChipState.diverged => theme.danger,
    };
    final fill = tone?.withValues(alpha: 0.1);
    final toneText = switch (state) {
      GitChipState.clean => null,
      GitChipState.uncommitted => theme.amberText,
      GitChipState.ahead => ghReadable(theme.accentBright, Color.alphaBlend(fill!, theme.base), toward: theme.ink),
      GitChipState.behind => theme.mintText,
      GitChipState.diverged => theme.dangerText,
    };
    final ahead = status.ahead ?? 0;
    final behind = status.behind ?? 0;
    final countTips = [
      if (ahead > 0) ghTr('git:commits_to_push', count: ahead),
      if (behind > 0) ghTr('git:commits_to_pull', count: behind),
    ];
    final tooltip = inline
        ? (countTips.isEmpty ? null : countTips.join(', '))
        : ['$branch · ${status.hasUncommitted ? tr.git_uncommitted : tr.git_clean}', ...countTips].join(', ');
    // The border replaces a pixel of padding so every state keeps the chip's size.
    final padding = inline
        ? EdgeInsets.symmetric(horizontal: theme.space(1.5) - 1, vertical: math.max(0, theme.space(0.5) - 1))
        : EdgeInsets.symmetric(horizontal: theme.space(2) - 1, vertical: theme.space(1) - 1);
    final textSize = inline ? GhTextSize.x3s : GhTextSize.x2s;

    return GhPressable(
      onPressed: onPressed,
      disabledOpacity: disabledOpacity,
      semanticLabel: tr.git_sidebar,
      tooltip: tooltip,
      borderRadius: radius,
      builder: (context, states) {
        final hover = states.active;
        final color = toneText ?? (hover ? theme.ink : theme.muted);
        final background = tone == null
            ? (inline && !hover ? theme.raised.withValues(alpha: 0) : theme.raised)
            : tone.withValues(alpha: hover && !inline ? 0.15 : 0.1);
        return GhAnimatedBox(
          color: background,
          border: Border.all(color: tone?.withValues(alpha: 0.25) ?? theme.outline.withValues(alpha: 0)),
          borderRadius: radius,
          padding: padding,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: theme.space(1.5),
            children: [
              icon?.call(color) ?? GhIcon(GhIcons.gitBranch, size: theme.space(3), color: color),
              if (branch.isNotEmpty || !inline)
                Flexible(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: inline ? theme.space(24) : double.infinity),
                    child: Text(
                      branch.isNotEmpty ? branch : tr.git_sidebar,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: inline
                          ? theme.text(size: textSize, weight: GhWeight.medium, mono: true, color: color)
                          : theme.text(size: textSize, color: color),
                    ),
                  ),
                ),
              if (counts.isNotEmpty)
                Text(
                  counts,
                  maxLines: 1,
                  softWrap: false,
                  style: theme
                      .text(size: textSize, weight: GhWeight.medium, mono: true, color: color)
                      .copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
                ),
              if (!inline && status.hasUncommitted)
                Container(
                  width: theme.space(1.5),
                  height: theme.space(1.5),
                  decoration: BoxDecoration(color: theme.amber, shape: BoxShape.circle),
                ),
            ],
          ),
        );
      },
    );
  }
}
