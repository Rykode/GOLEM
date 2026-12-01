import 'package:flutter_test/flutter_test.dart';
import 'package:godothub/logic/commit_playtime.dart';
import 'package:godothub/src/rust/api/types.dart';

int ms(DateTime t) => t.toUtc().millisecondsSinceEpoch;
TimeSession session(DateTime start, int minutes) => TimeSession(startMs: ms(start), seconds: minutes * 60);
String key(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

void main() {
  final base = DateTime(2026, 11, 20, 9);

  group('workBetween', () {
    test('sums sessions overlapping the window exactly', () {
      final t = ProjectTime(
        sessions: [session(base, 60), session(base.add(const Duration(hours: 3)), 30), session(base.add(const Duration(hours: 10)), 45)],
        daily: const {},
      );
      final r = workBetween(t, base.add(const Duration(hours: 2)), base.add(const Duration(hours: 5)));
      expect(r.value, const Duration(minutes: 30));
      expect(r.approximate, isFalse);
    });

    test('clamps a session that straddles the window edges', () {
      final t = ProjectTime(sessions: [session(base, 120)], daily: const {});
      // Window 09:30 to 10:15 sits inside the 09:00-11:00 session.
      final r = workBetween(t, base.add(const Duration(minutes: 30)), base.add(const Duration(minutes: 75)));
      expect(r.value, const Duration(minutes: 45));
      // Window starting before the first session counts only the overlapping part.
      final r2 = workBetween(
        ProjectTime(sessions: [session(base, 120), session(base.subtract(const Duration(days: 1)), 10)], daily: const {}),
        base.subtract(const Duration(hours: 1)),
        base.add(const Duration(hours: 1)),
      );
      expect(r2.value, const Duration(hours: 1));
    });

    test('overlapping sessions are not counted twice', () {
      final t = ProjectTime(sessions: [session(base, 60), session(base.add(const Duration(minutes: 30)), 60)], daily: const {});
      final r = workBetween(t, base.subtract(const Duration(hours: 1)), base.add(const Duration(hours: 5)));
      expect(r.value, const Duration(minutes: 90));
    });

    test('falls back to daily totals proportionally by day and marks the value approximate', () {
      final d1 = DateTime(2026, 9, 1);
      final d2 = DateTime(2026, 9, 2);
      // One retained session far later; the window is before it, so only daily data covers it.
      final t = ProjectTime(sessions: [session(DateTime(2026, 11, 1, 10), 20)], daily: {key(d1): 7200, key(d2): 3600});
      // Second half of day 1 plus first half of day 2 (day lengths follow the local zone, so use real midpoints).
      final mid1 = DateTime(2026, 9, 1, 12);
      final mid2 = DateTime(2026, 9, 2, 12);
      final r = workBetween(t, mid1, mid2);
      expect(r.approximate, isTrue);
      expect(r.value.inMinutes, closeTo(60 + 30, 2));
    });

    test('a window covering a whole local day yields exactly that day', () {
      // True in every zone, including 23 and 25 hour DST days, because the fraction uses the real day length.
      for (final day in [DateTime(2026, 3, 8), DateTime(2026, 3, 29), DateTime(2026, 10, 25), DateTime(2026, 11, 1)]) {
        final t = ProjectTime(sessions: [session(DateTime(2026, 12, 1), 5)], daily: {key(day): 3600});
        final r = workBetween(t, DateTime(day.year, day.month, day.day), DateTime(day.year, day.month, day.day + 1));
        expect(r.value, const Duration(hours: 1), reason: '$day');
        expect(r.approximate, isTrue);
      }
    });

    test('daily fallback does not double count the sessions of the boundary day', () {
      final day = DateTime(2026, 11, 20);
      // Daily says 3h on the day; 1h of it is the retained session after the boundary.
      final t = ProjectTime(sessions: [session(DateTime(2026, 11, 20, 12), 60)], daily: {key(day): 3 * 3600});
      final r = workBetween(t, DateTime(2026, 11, 20), DateTime(2026, 11, 20, 12));
      expect(r.value, const Duration(hours: 2));
      expect(r.approximate, isTrue);
    });

    test('mixes the daily part before retained sessions with the exact part after them', () {
      final t = ProjectTime(
        sessions: [session(DateTime(2026, 11, 20, 12), 30)],
        daily: {key(DateTime(2026, 11, 19)): 3600, key(DateTime(2026, 11, 20)): 1800},
      );
      final r = workBetween(t, DateTime(2026, 11, 19, 12), DateTime(2026, 11, 20, 13));
      // Half of day 19 (30m) + session 30m; day 20 has no unexplained time.
      expect(r.value, const Duration(minutes: 60));
      expect(r.approximate, isTrue);
    });

    test('no tracking data or an empty window gives a hidden zero', () {
      expect(workBetween(const ProjectTime(sessions: [], daily: {}), base, base.add(const Duration(days: 1))).hidden, isTrue);
      final t = ProjectTime(sessions: [session(base, 60)], daily: const {});
      expect(workBetween(t, base.add(const Duration(days: 1)), base.add(const Duration(days: 2))).hidden, isTrue);
      expect(workBetween(t, base, base).hidden, isTrue);
      expect(workBetween(t, base.add(const Duration(hours: 1)), base).hidden, isTrue);
    });

    test('a window over 14 days is capped to the last 14 days and marked approximate', () {
      final end = DateTime(2026, 12, 1, 12);
      final t = ProjectTime(
        sessions: [session(end.subtract(const Duration(days: 20)), 60), session(end.subtract(const Duration(days: 3)), 30)],
        daily: const {},
      );
      final r = workBetween(t, end.subtract(const Duration(days: 40)), end);
      expect(r.value, const Duration(minutes: 30));
      expect(r.approximate, isTrue);
      expect(r.capped, isTrue);
    });

    test('works on UTC epoch milliseconds, so the zone of the inputs does not matter', () {
      final t = ProjectTime(sessions: [session(DateTime.utc(2026, 3, 8, 6), 120)], daily: const {});
      final a = workBetween(t, DateTime.utc(2026, 3, 8, 6, 30), DateTime.utc(2026, 3, 8, 7, 30));
      final b = workBetween(t, DateTime.utc(2026, 3, 8, 6, 30).toLocal(), DateTime.utc(2026, 3, 8, 7, 30).toLocal());
      expect(a.value, const Duration(hours: 1));
      expect(b.value, a.value);
    });
  });

  group('workForCommit', () {
    test("the first commit uses the repo's first tracked day", () {
      final t = ProjectTime(sessions: [session(DateTime(2026, 11, 25, 10), 40)], daily: {key(DateTime(2026, 11, 22)): 5400});
      expect(t.firstTrackedMs, ms(DateTime(2026, 11, 22)));
      final r = workForCommit(t, null, DateTime(2026, 11, 23));
      expect(r.value, const Duration(minutes: 90));
      expect(r.approximate, isTrue);
    });

    test('uses the parent time as the window start when there is one', () {
      final t = ProjectTime(sessions: [session(base, 60)], daily: const {});
      final r = workForCommit(t, base, base.add(const Duration(hours: 2)));
      expect(r.value, const Duration(hours: 1));
    });

    test('a first commit older than any tracking is hidden', () {
      final t = ProjectTime(sessions: [session(base, 60)], daily: const {});
      expect(workForCommit(t, null, base.subtract(const Duration(days: 2))).hidden, isTrue);
      expect(workForCommit(const ProjectTime(sessions: [], daily: {}), null, base).hidden, isTrue);
    });
  });

  test('ProjectTime.fromTracked turns spans into sessions and drops junk', () {
    final t = ProjectTime.fromTracked(
      ProjectTimeSessions(
        sessions: [
          const TimeSessionSpan(startMs: 5000000, endMs: 5060000),
          const TimeSessionSpan(startMs: 1000, endMs: 61000),
          const TimeSessionSpan(startMs: 9000, endMs: 9000),
        ],
        daily: [
          DailyTime(date: '2026-11-20', seconds: BigInt.from(100)),
          DailyTime(date: 'bad', seconds: BigInt.one),
        ],
      ),
    );
    expect(t.sessions.map((s) => (s.startMs, s.seconds)), [(1000, 60), (5000000, 60)]);
    expect(t.daily, {'2026-11-20': 100});
    expect(ProjectTime.fromTracked(const ProjectTimeSessions(sessions: [], daily: [])).isEmpty, isTrue);
  });

  test('formatPlaytime shows hours and minutes, and a floor for under a minute', () {
    expect(formatPlaytime(const Duration(hours: 2, minutes: 10, seconds: 40)), '2h 10m');
    expect(formatPlaytime(const Duration(minutes: 5)), '5m');
    expect(formatPlaytime(const Duration(seconds: 20)), '<1m');
    expect(formatPlaytime(const Duration(hours: 3)), '3h');
  });
}
