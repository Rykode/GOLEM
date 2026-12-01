import 'dart:math' as math;

import '../src/rust/api/types.dart';

/// Time tracked for one project, as the core reports it: recent sessions (kept 30 days, at most 200) and `daily` totals per
/// local day that are kept for good.
class TimeSession {
  const TimeSession({required this.startMs, required this.seconds});

  /// UTC epoch milliseconds.
  final int startMs;
  final int seconds;

  int get endMs => startMs + seconds * 1000;
}

class ProjectTime {
  const ProjectTime({required this.sessions, required this.daily});

  final List<TimeSession> sessions;

  /// Seconds per local day, keyed `YYYY-MM-DD`.
  final Map<String, int> daily;

  /// Builds the value from what the core reports for the project folder.
  factory ProjectTime.fromTracked(ProjectTimeSessions tracked) {
    final sessions = <TimeSession>[
      for (final s in tracked.sessions)
        if (s.endMs > s.startMs) TimeSession(startMs: s.startMs, seconds: (s.endMs - s.startMs) ~/ 1000),
    ]..sort((a, b) => a.startMs.compareTo(b.startMs));
    final daily = <String, int>{
      for (final d in tracked.daily)
        if (_dayStart(d.date) != null) d.date: d.seconds.toInt(),
    };
    return ProjectTime(sessions: sessions, daily: daily);
  }

  bool get isEmpty => sessions.every((s) => s.seconds <= 0) && daily.values.every((v) => v <= 0);

  /// The first moment anything was tracked: the earlier of the first tracked day (its midnight) and the first session.
  int? get firstTrackedMs {
    int? first;
    for (final key in daily.keys) {
      final start = _dayStart(key);
      if (start != null && daily[key]! > 0 && (first == null || start < first)) first = start;
    }
    for (final s in sessions) {
      if (s.seconds > 0 && (first == null || s.startMs < first)) first = s.startMs;
    }
    return first;
  }
}

class PlaytimeEstimate {
  const PlaytimeEstimate(this.value, {this.approximate = false, this.capped = false});

  static const none = PlaytimeEstimate(Duration.zero);

  final Duration value;

  /// True when part of the value comes from daily totals (sessions are gone) or the window was capped.
  final bool approximate;

  /// True when the window was longer than [playtimeWindowCap] and only its last part was counted.
  final bool capped;

  /// Nothing to show: no data, or no tracked time in the window.
  bool get hidden => value <= Duration.zero;
}

/// A window longer than this counts only its last [playtimeWindowCap]; a long gap says little about one commit.
const playtimeWindowCap = Duration(days: 14);

const _capMs = 14 * 24 * 60 * 60 * 1000;

/// Local midnight of a `YYYY-MM-DD` key as UTC epoch milliseconds, or null for a malformed key.
int? _dayStart(String key) {
  final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(key);
  if (m == null) return null;
  return DateTime(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!)).toUtc().millisecondsSinceEpoch;
}

String _dayKey(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// Milliseconds of [t]'s sessions inside [from, to], with overlapping sessions counted once.
int _sessionMs(List<TimeSession> sessions, int from, int to) {
  if (to <= from) return 0;
  var total = 0;
  var cursor = from;
  for (final s in sessions) {
    if (s.seconds <= 0) continue;
    final start = math.max(s.startMs, cursor);
    final end = math.min(s.endMs, to);
    if (end > start) {
      total += end - start;
      cursor = end;
    }
    if (cursor >= to) break;
  }
  return total;
}

/// Tracked time between [from] and [to]. Sessions that overlap the window count exactly (clamped to it). Where the sessions are
/// gone (they are kept 30 days) the daily totals stand in, split by the part of each local day the window covers, and the
/// result is approximate. Everything is computed on UTC epoch milliseconds, so daylight saving never skews a window.
PlaytimeEstimate workBetween(ProjectTime t, DateTime from, DateTime to) {
  var f = from.toUtc().millisecondsSinceEpoch;
  final e = to.toUtc().millisecondsSinceEpoch;
  if (e <= f || t.isEmpty) return PlaytimeEstimate.none;
  var capped = false;
  if (e - f > _capMs) {
    f = e - _capMs;
    capped = true;
  }
  // Sessions are sorted by start (ProjectTime.fromJson sorts them); this keeps hand-built values safe too.
  final sessions = [...t.sessions]..sort((a, b) => a.startMs.compareTo(b.startMs));
  final floor = sessions.isEmpty ? null : sessions.first.startMs;

  var ms = 0;
  var approximate = capped;
  final dailyEnd = floor == null ? e : math.min(e, floor);
  if (dailyEnd > f) {
    final share = _dailyShare(t.daily, sessions, f, dailyEnd, floor);
    if (share > 0) approximate = true;
    ms += share;
  }
  if (floor != null && e > floor) ms += _sessionMs(sessions, math.max(f, floor), e);
  if (ms <= 0) return PlaytimeEstimate.none;
  return PlaytimeEstimate(
    Duration(milliseconds: ms),
    approximate: approximate,
    capped: capped,
  );
}

/// The daily totals' share of [f, end): each local day contributes the part of it the window covers. A day that holds the
/// start of the retained sessions only owes the time before them, and its total is reduced by what its sessions explain.
int _dailyShare(Map<String, int> daily, List<TimeSession> sessions, int f, int end, int? floor) {
  var total = 0.0;
  final first = DateTime.fromMillisecondsSinceEpoch(f);
  var day = DateTime(first.year, first.month, first.day);
  while (true) {
    final dayStart = day.toUtc().millisecondsSinceEpoch;
    if (dayStart >= end) break;
    final next = DateTime(day.year, day.month, day.day + 1);
    final dayEnd = next.toUtc().millisecondsSinceEpoch;
    final seconds = daily[_dayKey(day)] ?? 0;
    if (seconds > 0) {
      var effectiveEnd = dayEnd;
      var remaining = seconds * 1000;
      if (floor != null && floor < dayEnd) {
        effectiveEnd = math.max(dayStart, floor);
        remaining = math.max(0, remaining - _sessionMs(sessions, dayStart, dayEnd));
      }
      final length = effectiveEnd - dayStart;
      if (length > 0 && remaining > 0) {
        final overlap = math.min(end, effectiveEnd) - math.max(f, dayStart);
        if (overlap > 0) total += remaining * (overlap / length);
      }
    }
    day = next;
  }
  return total.round();
}

/// The playtime of one commit: from its first parent's time (null for a root commit, which starts at the first tracked day)
/// to its own time.
PlaytimeEstimate workForCommit(ProjectTime t, DateTime? parentTime, DateTime commitTime) {
  final DateTime from;
  if (parentTime != null) {
    from = parentTime;
  } else {
    final first = t.firstTrackedMs;
    if (first == null) return PlaytimeEstimate.none;
    from = DateTime.fromMillisecondsSinceEpoch(first, isUtc: true);
  }
  return workBetween(t, from, commitTime);
}

/// `2h 10m`, `5m`, `3h`, or `<1m`.
String formatPlaytime(Duration d) {
  final minutes = d.inMinutes;
  if (minutes < 1) return '<1m';
  final h = minutes ~/ 60;
  final m = minutes % 60;
  if (h == 0) return '${m}m';
  return m == 0 ? '${h}h' : '${h}h ${m}m';
}
