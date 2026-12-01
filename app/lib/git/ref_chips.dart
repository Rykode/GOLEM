import 'package:material_ui/material_ui.dart';

import '../design/design.dart';
import '../src/rust/api/types.dart';
import '../ui/reusables/card_kit.dart';
import 'git_actions.dart';

/// How many chips a commit row shows before the rest fold into a "+N" chip.
const int refChipsVisible = 2;

GhTone refTone(RefLabel ref) => switch (ref.kind) {
  RefKind.head => GhTone.accent,
  RefKind.branch => ref.current ? GhTone.accent : GhTone.mint,
  RefKind.remote => GhTone.muted,
  RefKind.tag => GhTone.amber,
};

String refTip(RefLabel ref) => switch (ref.kind) {
  RefKind.head => gitTr('ref_tip_head'),
  RefKind.branch => gitTr(ref.current ? 'ref_tip_current_branch' : 'ref_tip_branch', args: {'name': ref.name}),
  RefKind.remote => gitTr('ref_tip_remote', args: {'name': ref.name}),
  RefKind.tag => gitTr('ref_tip_tag', args: {'name': ref.name}),
};

/// The branch, remote, tag and HEAD labels of one commit, as small chips. Long names are cut short (the tooltip has them
/// whole) and labels past [visible] fold into one "+N" chip whose tooltip lists them. Colours come from the theme's tones.
class RefChips extends StatelessWidget {
  const RefChips({super.key, required this.refs, this.visible = refChipsVisible, this.chipWidth = 96});

  final List<RefLabel> refs;
  final int visible;
  final double chipWidth;

  @override
  Widget build(BuildContext context) {
    if (refs.isEmpty) return const SizedBox.shrink();
    final theme = GhTheme.of(context);
    // With room for one chip, the checked-out branch says more than HEAD, which it already implies.
    final all = visible == 1 && refs.any((r) => r.current) ? refs.where((r) => r.kind != RefKind.head).toList() : refs;
    final shown = all.take(visible).toList();
    final rest = all.skip(visible).toList();
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: theme.space(1),
      children: [
        for (final ref in shown)
          Flexible(
            child: GhBadge(
              key: ValueKey('git-ref:${ref.kind.name}:${ref.name}'),
              label: ref.name,
              tone: refTone(ref),
              icon: switch (ref.kind) {
                RefKind.head => null,
                RefKind.tag => GhIcons.tags,
                _ => GhIcons.gitBranch,
              },
              mono: true,
              tooltip: refTip(ref),
              maxWidth: chipWidth,
            ),
          ),
        if (rest.isNotEmpty)
          GhBadge(
            key: const ValueKey('git-ref-more'),
            label: '+${rest.length}',
            tone: GhTone.muted,
            mono: true,
            tooltip: rest.map((r) => r.name).join('\n'),
          ),
      ],
    );
  }
}
