import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../api/api.dart';
import '../design/design.dart';
import '../logic/duration.dart';
import '../logic/locale.dart';
import '../logic/project_sort.dart';
import '../motion/motion.dart';
import '../motion/shared_ticker.dart';
import '../src/rust/api/types.dart';
import '../ui/core/button.dart';
import '../ui/core/i18n.dart';
import '../ui/core/tooltip.dart';
import '../ui/feedback/modal_shell.dart';

bool isSameLocalDay(int aMs, int bMs) {
  final a = DateTime.fromMillisecondsSinceEpoch(aMs);
  final b = DateTime.fromMillisecondsSinceEpoch(bMs);
  return a.year == b.year && a.month == b.month && a.day == b.day;
}

DateTime startOfLocalWeek(int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  return DateTime(d.year, d.month, d.day - (d.weekday - 1));
}

bool isSameLocalWeek(int aMs, int bMs) => startOfLocalWeek(aMs) == startOfLocalWeek(bMs);

/// One bar of the weekly chart.
class _Day {
  _Day(this.date, this.seconds, DateTime today) : isToday = date == today, isFuture = date.isAfter(today);

  final DateTime date;
  final int seconds;
  final bool isToday;
  final bool isFuture;
}

class TimeTrackerModal extends StatefulWidget {
  const TimeTrackerModal({super.key, required this.project, required this.onClose, this.loadActivity});

  final Project project;
  final VoidCallback onClose;
  final Future<List<(String, BigInt)>> Function(String projectId)? loadActivity;

  @override
  State<TimeTrackerModal> createState() => _TimeTrackerModalState();
}

class _TimeTrackerModalState extends State<TimeTrackerModal> {
  List<(String, int)> _weekly = const [];
  bool _loading = true;
  String? _error;
  int? _hovered;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    if (_error != null) {
      setState(() {
        _error = null;
        _loading = true;
      });
    }
    (widget.loadActivity ?? Api.getProjectActivity)(widget.project.id).then(
      (data) {
        if (mounted) {
          setState(() {
            _weekly = [for (final (key, seconds) in data) (key, seconds.toInt())];
            _loading = false;
          });
        }
      },
      onError: (Object e) {
        if (mounted) {
          setState(() {
            _error = '$e';
            _loading = false;
          });
        }
      },
    );
  }

  static const _tabular = [FontFeature.tabularFigures()];

  List<_Day> _days(DateTime today) => [
    for (final (key, seconds) in _weekly)
      if (DateTime.tryParse('${key}T00:00:00') case final date?) _Day(date, seconds, today),
  ];

  String _shortDate(DateTime date) => formatLocaleDate(date, const GhDateFormatOptions(month: GhDatePart.short, day: GhDatePart.numeric));

  String _weekday(DateTime date, {bool long = false}) =>
      formatLocaleDate(date, GhDateFormatOptions(weekday: long ? GhDatePart.long : GhDatePart.short));

  // ---- summary ---------------------------------------------------------------------------------

  Widget _label(GhTheme theme, String text) => Text(
    text,
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: theme.text(size: GhTextSize.xs, weight: GhWeight.semibold, color: theme.mutedText(0.85)),
  );

  /// A small solid dot and a word; no pill, border or glow.
  Widget _live(GhTheme theme, String text) => Row(
    mainAxisSize: MainAxisSize.min,
    spacing: theme.space(1.5),
    children: [
      Container(
        width: theme.space(1.5),
        height: theme.space(1.5),
        decoration: BoxDecoration(color: theme.mint, shape: BoxShape.circle),
      ),
      Text(
        text,
        style: theme.text(size: GhTextSize.x2s, weight: GhWeight.semibold, color: theme.mintText),
      ),
    ],
  );

  Widget _hero(BuildContext context, int now) {
    final theme = GhTheme.of(context);
    final tr = context.tr.common;
    final project = widget.project;
    final start = project.sessionStartedAtMs?.toInt();
    final live = start != null ? math.max(0, now - start) : 0;
    final todayMs = project.timeTodaySeconds.toInt() * 1000 + (start != null && isSameLocalDay(start, now) ? live : 0);
    final week = project.timeWeekSeconds.toInt() * 1000 + (start != null && isSameLocalWeek(start, now) ? live : 0);
    final total = effectiveTotalMs(project, now);

    final primary = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: theme.space(2),
      children: [
        Wrap(
          spacing: theme.space(2),
          runSpacing: theme.space(1.5),
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [_label(theme, tr.time_this_week), if (start != null) _live(theme, tr.time_tracking_now)],
        ),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: AlignmentDirectional.centerStart,
          child: Text(
            formatDuration(week),
            maxLines: 1,
            style: theme
                .text(size: GhTextSize.x4l, weight: GhWeight.bold, color: theme.ink, letterSpacingEm: -0.02)
                .copyWith(fontFeatures: _tabular),
          ),
        ),
      ],
    );

    Widget secondary(String label, int ms) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: theme.space(1.5),
      children: [
        _label(theme, label),
        Text(
          formatDuration(ms),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.text(size: GhTextSize.x2l, weight: GhWeight.semibold, color: theme.ink).copyWith(fontFeatures: _tabular),
        ),
      ],
    );

    Widget divider({bool horizontal = false}) =>
        Container(width: horizontal ? double.infinity : 1, height: horizontal ? 1 : null, color: theme.line.withValues(alpha: 0.8));

    return Container(
      padding: EdgeInsets.all(theme.space(5)),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(theme.radiusCard),
        color: theme.raised,
        border: Border.all(color: theme.line.withValues(alpha: 0.7)),
      ),
      child: LayoutBuilder(
        builder: (context, box) {
          final todayBlock = secondary(tr.time_today, todayMs);
          return box.maxWidth < 460
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: theme.space(4),
                  children: [
                    primary,
                    divider(horizontal: true),
                    Row(
                      children: [
                        Expanded(child: todayBlock),
                        Expanded(child: secondary(tr.time_all_time, total)),
                      ],
                    ),
                  ],
                )
              : IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(flex: 5, child: primary),
                      Padding(
                        padding: EdgeInsets.symmetric(horizontal: theme.space(5)),
                        child: divider(),
                      ),
                      Expanded(flex: 3, child: todayBlock),
                      Padding(
                        padding: EdgeInsets.symmetric(horizontal: theme.space(5)),
                        child: divider(),
                      ),
                      Expanded(flex: 3, child: secondary(tr.time_all_time, total)),
                    ],
                  ),
                );
        },
      ),
    );
  }

  // ---- chart -----------------------------------------------------------------------------------

  Widget _chartCard(BuildContext context, GhTheme theme, List<_Day> days, int weekTotal) {
    final tr = context.tr.common;
    final motion = GhMotion.of(context);
    final maxSeconds = days.fold<int>(0, (acc, d) => math.max(acc, d.seconds));
    final elapsed = days.where((d) => !d.isFuture).toList();
    final active = elapsed.where((d) => d.seconds > 0).length;
    final average = elapsed.isEmpty ? 0 : (weekTotal / elapsed.length).round();
    _Day? best;
    for (final d in days) {
      if (d.seconds > 0 && (best == null || d.seconds > best.seconds)) best = d;
    }

    final chartHeight = theme.space(38);
    final labelSpace = theme.space(6);

    Widget bars() {
      if (_loading) {
        const placeholder = [0.35, 0.55, 0.45, 0.75, 0.4, 0.6, 0.3];
        return Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            for (final f in placeholder)
              Expanded(
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: FractionallySizedBox(
                    widthFactor: 0.58,
                    heightFactor: f * 0.8,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: theme.overlay.withValues(alpha: 0.7),
                        borderRadius: BorderRadius.vertical(top: Radius.circular(theme.radiusSm)),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      }
      if (_error != null) {
        return Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            spacing: theme.space(2),
            children: [
              Text(
                ghTr('view_error_title'),
                style: theme.text(size: GhTextSize.sm, color: theme.mutedText(0.8)),
              ),
              GhButton(onPressed: _load, label: ghTr('retry'), icon: GhIcons.refresh, variant: GhButtonVariant.outline),
            ],
          ),
        );
      }
      if (weekTotal == 0) {
        return Center(
          child: Text(
            tr.time_weekly_empty,
            style: theme.text(size: GhTextSize.sm, color: theme.mutedText(0.7)),
          ),
        );
      }
      return Row(
        children: [
          for (var i = 0; i < days.length; i++)
            Expanded(
              child: MouseRegion(
                onEnter: (_) => setState(() => _hovered = i),
                onExit: (_) => setState(() => _hovered = _hovered == i ? null : _hovered),
                child: GhTooltip(
                  message: days[i].isFuture
                      ? _weekday(days[i].date, long: true)
                      : '${_weekday(days[i].date, long: true)} · ${formatDuration(days[i].seconds * 1000)}',
                  child: Semantics(
                    label: '${_weekday(days[i].date, long: true)}: ${formatDuration(days[i].seconds * 1000)}',
                    child: _DayBar(
                      day: days[i],
                      fraction: maxSeconds == 0 ? 0 : days[i].seconds / maxSeconds,
                      hovered: _hovered == i,
                      labelSpace: labelSpace,
                      duration: motion.css(GhDurations.progress),
                      label: formatDuration(days[i].seconds * 1000),
                    ),
                  ),
                ),
              ),
            ),
        ],
      );
    }

    Widget dayLabels() => Row(
      children: [
        if (!_loading && weekTotal > 0)
          for (var i = 0; i < days.length; i++)
            Expanded(
              child: Center(
                child: Text(
                  _weekday(days[i].date),
                  maxLines: 1,
                  style: theme.text(
                    size: GhTextSize.x2s,
                    weight: days[i].isToday || _hovered == i ? GhWeight.semibold : GhWeight.normal,
                    color: days[i].isToday
                        ? theme.accentBright
                        : _hovered == i
                        ? theme.ink
                        : theme.mutedText(days[i].isFuture ? 0.4 : 0.7),
                  ),
                ),
              ),
            ),
      ],
    );

    Widget insight(String label, String value, {String? sub}) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        spacing: theme.space(0.5),
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.text(size: GhTextSize.x2s, color: theme.mutedText(0.75)),
          ),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.text(size: GhTextSize.sm, weight: GhWeight.semibold, color: theme.ink).copyWith(fontFeatures: _tabular),
          ),
          if (sub != null)
            Text(
              sub,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.text(size: GhTextSize.x2s, color: theme.mutedText(0.65)).copyWith(fontFeatures: _tabular),
            ),
        ],
      ),
    );

    Widget insightDivider() => Container(width: 1, height: theme.space(8), color: theme.line.withValues(alpha: 0.8));

    final hasData = !_loading && weekTotal > 0;
    return Container(
      padding: EdgeInsets.all(theme.space(5)),
      decoration: BoxDecoration(
        color: theme.raised,
        borderRadius: BorderRadius.circular(theme.radiusCard),
        border: Border.all(color: theme.line.withValues(alpha: 0.7)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  tr.time_weekly_chart,
                  style: theme.text(size: GhTextSize.sm, weight: GhWeight.semibold, color: theme.ink),
                ),
              ),
              if (days.isNotEmpty)
                Text(
                  '${_shortDate(days.first.date)} – ${_shortDate(days.last.date)}',
                  style: theme.text(size: GhTextSize.xs, color: theme.mutedText(0.8)).copyWith(fontFeatures: _tabular),
                ),
            ],
          ),
          SizedBox(height: theme.space(4)),
          SizedBox(
            height: chartHeight,
            child: Stack(
              children: [
                Positioned.fill(
                  child: CustomPaint(
                    painter: _GridPainter(
                      color: theme.line.withValues(alpha: hasData ? 0.55 : 0.3),
                      topInset: labelSpace,
                    ),
                  ),
                ),
                bars(),
              ],
            ),
          ),
          SizedBox(height: theme.space(2)),
          dayLabels(),
          SizedBox(height: theme.space(4)),
          Container(height: 1, color: theme.line.withValues(alpha: 0.6)),
          SizedBox(height: theme.space(4)),
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: theme.space(4),
              children: [
                insight(tr.time_daily_average, hasData ? formatDuration(average * 1000) : '—'),
                insightDivider(),
                insight(
                  tr.time_best_day,
                  best == null ? '—' : _weekday(best.date, long: true),
                  sub: best == null ? null : formatDuration(best.seconds * 1000),
                ),
                insightDivider(),
                insight(tr.time_active_days, _loading ? '—' : '$active / ${elapsed.length}'),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = GhTheme.of(context);
    final tr = context.tr.common;
    final nowDate = DateTime.now();
    final days = _days(DateTime(nowDate.year, nowDate.month, nowDate.day));
    final weekTotal = days.fold<int>(0, (acc, d) => acc + d.seconds);
    return GhModalShell(
      icon: GhIcon(GhIcons.stopwatch, size: theme.space(5), color: theme.accentBright),
      title: tr.time_tracked_title,
      maxWidth: GhModalWidth.xl,
      onClose: widget.onClose,
      child: Padding(
        padding: EdgeInsets.fromLTRB(theme.space(6), theme.space(4), theme.space(6), theme.space(6)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: theme.space(4),
          children: [
            if (widget.project.sessionStartedAtMs != null)
              GhNow(builder: (context, now) => _hero(context, now.millisecondsSinceEpoch))
            else
              _hero(context, nowDate.millisecondsSinceEpoch),
            _chartCard(context, theme, days, weekTotal),
          ],
        ),
      ),
    );
  }
}

/// One day of the chart: a rounded bar that grows up from the baseline, its value above it.
class _DayBar extends StatelessWidget {
  const _DayBar({
    required this.day,
    required this.fraction,
    required this.hovered,
    required this.labelSpace,
    required this.duration,
    required this.label,
  });

  final _Day day;
  final double fraction;
  final bool hovered;
  final double labelSpace;
  final Duration duration;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = GhTheme.of(context);
    return LayoutBuilder(
      builder: (context, box) {
        final available = math.max(0.0, box.maxHeight - labelSpace);
        final barWidth = (box.maxWidth * 0.58).clamp(10.0, 46.0);
        final hasTime = day.seconds > 0;
        final target = hasTime ? math.max(fraction * available, theme.space(1.5)) : 0.0;
        return Stack(
          alignment: Alignment.bottomCenter,
          children: [
            if (day.isToday || hovered)
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: theme.accent.withValues(alpha: day.isToday ? 0.08 : 0.05),
                    borderRadius: BorderRadius.circular(theme.radiusItem),
                  ),
                ),
              ),
            // Baseline stub: every day has a mark, so a zero day reads as "nothing", not "missing".
            Positioned(
              bottom: 0,
              child: Container(
                width: barWidth,
                height: 3,
                decoration: BoxDecoration(
                  color: theme.line.withValues(alpha: day.isFuture ? 0.35 : 0.8),
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            ),
            TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: target),
              duration: duration,
              curve: Curves.easeOutCubic,
              builder: (context, height, _) => Stack(
                alignment: Alignment.bottomCenter,
                clipBehavior: Clip.none,
                children: [
                  if (height > 0)
                    Positioned(
                      bottom: 0,
                      child: AnimatedContainer(
                        duration: GhDurations.color,
                        width: barWidth,
                        height: height,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.vertical(
                            top: Radius.circular(theme.radiusSm),
                            bottom: Radius.circular(theme.radiusSm),
                          ),
                          color: hovered ? theme.accentBright : (day.isToday ? theme.accent : theme.accent.withValues(alpha: 0.6)),
                        ),
                      ),
                    ),
                  if (hasTime)
                    Positioned(
                      bottom: height + theme.space(1.5),
                      child: Opacity(
                        opacity: duration == Duration.zero ? 1 : (height / math.max(target, 1)).clamp(0.0, 1.0),
                        child: Text(
                          label,
                          maxLines: 1,
                          softWrap: false,
                          style: theme
                              .text(
                                size: GhTextSize.x2s,
                                weight: hovered || day.isToday ? GhWeight.semibold : GhWeight.medium,
                                color: hovered || day.isToday ? theme.ink : theme.mutedText(0.85),
                              )
                              .copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _GridPainter extends CustomPainter {
  const _GridPainter({required this.color, required this.topInset});

  final Color color;
  final double topInset;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1;
    final usable = size.height - topInset;
    for (final f in const [0.0, 0.5, 1.0]) {
      final y = size.height - usable * f;
      // Dashed, so the grid stays behind the bars instead of competing with them.
      for (var x = 0.0; x < size.width; x += 8) {
        canvas.drawLine(Offset(x, y), Offset(math.min(x + 3, size.width), y), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_GridPainter old) => old.color != color || old.topInset != topInset;
}
