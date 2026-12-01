import 'package:material_ui/material_ui.dart';

import '../design/design.dart';
import '../logic/blame.dart';
import '../src/rust/api/types.dart';
import '../ui/core/interaction.dart';
import '../ui/core/tooltip.dart';
import '../ui/reusables/card_kit.dart';
import 'diff_body.dart';
import 'git_actions.dart';

double blameGutterWidth(GhTheme theme) => theme.rem(11);

/// The blame range behind one diff row, or null when the row has no line in the blamed file. [useOld] reads the row's
/// number in the old file (the blame of HEAD behind a staged diff); otherwise its number in the new file (the work tree,
/// or the revision the right side of the diff is).
BlameRange? blameRangeForRow(BlameIndex index, DiffRow row, {required bool useOld}) {
  if (row.isHeader) return null;
  final line = useOld ? (row.kind == 'add' ? null : row.oldNum) : (row.kind == 'delete' ? null : row.newNum);
  return line == null ? null : index.rangeAt(line);
}

String blameAgeText(({BlameAgeUnit unit, int count}) age) => switch (age.unit) {
  BlameAgeUnit.now => gitTr('blame_age_now'),
  BlameAgeUnit.minutes => gitTr('blame_age_minutes', args: {'n': age.count}),
  BlameAgeUnit.hours => gitTr('blame_age_hours', args: {'n': age.count}),
  BlameAgeUnit.days => gitTr('blame_age_days', args: {'n': age.count}),
  BlameAgeUnit.months => gitTr('blame_age_months', args: {'n': age.count}),
  BlameAgeUnit.years => gitTr('blame_age_years', args: {'n': age.count}),
};

const _tones = [GhTone.accent, GhTone.mint, GhTone.amber];

/// One row of the blame gutter. The first row of a range shows who, which commit and how long ago; the rows after it in the
/// same range only carry a coloured edge so the range reads as one block. Clicking opens the commit.
class BlameCell extends StatelessWidget {
  const BlameCell({super.key, required this.range, required this.continued, this.onOpenCommit});

  final BlameRange range;
  final bool continued;
  final ValueChanged<String>? onOpenCommit;

  @override
  Widget build(BuildContext context) {
    final theme = GhTheme.of(context);
    final uncommitted = range.uncommitted || range.hash.isEmpty;
    final tone = ghToneColors(theme, uncommitted ? GhTone.muted : _tones[blameColorIndex(range.author, _tones.length)]);
    final age = uncommitted ? null : blameAgeText(blameAge(range.time, DateTime.now()));
    final hash = blameShortHash(range.hash);
    final tip = uncommitted
        ? gitTr('blame_uncommitted')
        : [
            range.summary,
            [range.author, age].where((p) => p != null && p.isNotEmpty).join(' · '),
            hash,
          ].where((p) => p.isNotEmpty).join('\n');
    final open = uncommitted ? null : onOpenCommit;
    final edge = Container(
      width: 2,
      margin: EdgeInsetsDirectional.only(start: theme.space(1), end: theme.space(2)),
      color: tone.fg.withValues(alpha: continued ? 0.35 : 0.8),
    );
    final Widget body = continued
        ? Row(children: [edge])
        : Row(
            children: [
              edge,
              if (uncommitted)
                Expanded(
                  child: Text(
                    gitTr('blame_uncommitted'),
                    key: const ValueKey('git-blame-uncommitted'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.text(size: GhTextSize.x3s, color: theme.mutedText(0.5)),
                  ),
                )
              else ...[
                Container(
                  key: const ValueKey('git-blame-author'),
                  width: theme.space(5),
                  height: theme.space(4),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: tone.bg,
                    borderRadius: BorderRadius.circular(theme.radiusMd),
                    border: Border.all(color: tone.border),
                  ),
                  child: Text(
                    blameInitials(range.author),
                    maxLines: 1,
                    style: theme.text(size: GhTextSize.x3s, weight: GhWeight.semibold, color: tone.fg),
                  ),
                ),
                SizedBox(width: theme.space(1.5)),
                Text(
                  hash,
                  key: const ValueKey('git-blame-hash'),
                  maxLines: 1,
                  style: theme.text(size: GhTextSize.x3s, weight: GhWeight.medium, mono: true, color: theme.accentBright),
                ),
                const Spacer(),
                Flexible(
                  child: Text(
                    age ?? '',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.text(size: GhTextSize.x3s, color: theme.mutedText(0.6)),
                  ),
                ),
                SizedBox(width: theme.space(1.5)),
              ],
            ],
          );
    return GhTooltip(
      message: tip,
      child: GhPressable(
        key: uncommitted || continued ? null : ValueKey('git-blame-range:${range.start}'),
        onPressed: open == null ? null : () => open(range.hash),
        disabledOpacity: null,
        cursor: open == null ? SystemMouseCursors.basic : SystemMouseCursors.click,
        borderRadius: BorderRadius.zero,
        excludeChildSemantics: true,
        semanticLabel: uncommitted
            ? gitTr('blame_uncommitted')
            : [range.author, hash, age, range.summary].where((p) => p != null && p.isNotEmpty).join(', '),
        builder: (context, states) => Container(
          width: blameGutterWidth(theme),
          height: diffLineHeightFor(theme),
          color: states.highlighted && open != null ? theme.raised : null,
          child: body,
        ),
      ),
    );
  }
}

/// The blame gutter of one diff row: a cell, or an empty box of the same width for a row without a blamed line.
Widget blameGutterFor(
  BuildContext context,
  BlameIndex index,
  List<DiffRow> rows,
  int i, {
  required bool useOld,
  ValueChanged<String>? onOpenCommit,
}) {
  final theme = GhTheme.of(context);
  final range = blameRangeForRow(index, rows[i], useOld: useOld);
  if (range == null) return SizedBox(width: blameGutterWidth(theme), height: rows[i].heightFor(theme));
  final previous = i > 0 ? blameRangeForRow(index, rows[i - 1], useOld: useOld) : null;
  return BlameCell(range: range, continued: identical(previous, range), onOpenCommit: onOpenCommit);
}
