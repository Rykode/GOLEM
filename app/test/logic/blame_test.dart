import 'package:flutter_test/flutter_test.dart';
import 'package:godothub/logic/blame.dart';
import 'package:godothub/src/rust/api/types.dart';

BlameRange range(int start, int count, {String author = 'Ada Lovelace', String hash = 'abcdef0123456789', bool uncommitted = false}) =>
    BlameRange(
      start: start,
      count: count,
      hash: uncommitted ? '' : hash,
      author: uncommitted ? '' : author,
      time: uncommitted ? 0 : 1000,
      summary: uncommitted ? '' : 'summary',
      uncommitted: uncommitted,
      boundary: false,
    );

void main() {
  group('BlameIndex', () {
    final index = BlameIndex([range(1, 3), range(4, 1, uncommitted: true), range(5, 10)]);

    test('finds the range that holds a line, at the edges too', () {
      expect(index.rangeAt(1)?.start, 1);
      expect(index.rangeAt(3)?.start, 1);
      expect(index.rangeAt(4)?.uncommitted, isTrue);
      expect(index.rangeAt(5)?.start, 5);
      expect(index.rangeAt(14)?.start, 5);
    });

    test('a line outside every range has none', () {
      expect(index.rangeAt(0), isNull);
      expect(index.rangeAt(15), isNull);
      expect(BlameIndex(const []).rangeAt(1), isNull);
    });

    test('knows the last line and when a file is too long to show', () {
      expect(index.lastLine, 14);
      expect(index.tooLarge, isFalse);
      expect(BlameIndex([range(1, blameMaxLines + 1)]).tooLarge, isTrue);
      expect(BlameIndex([range(1, blameMaxLines)]).tooLarge, isFalse);
    });
  });

  group('author chips', () {
    test('initials come from the first and last word, or the start of a single name', () {
      expect(blameInitials('Ada Lovelace'), 'AL');
      expect(blameInitials('  grace  brewster murray hopper '), 'GH');
      expect(blameInitials('ryko'), 'RY');
      expect(blameInitials('x'), 'X');
      expect(blameInitials(''), '');
    });

    test('an author always gets the same colour', () {
      expect(blameColorIndex('Ada Lovelace', 3), blameColorIndex(' ada lovelace ', 3));
      expect(blameColorIndex('anyone', 3), inInclusiveRange(0, 2));
    });
  });

  group('relative age', () {
    final now = DateTime.fromMillisecondsSinceEpoch(1000000 * 1000);
    ({BlameAgeUnit unit, int count}) age(int secondsAgo) => blameAge(1000000 - secondsAgo, now);

    test('picks the coarsest unit that is at least one', () {
      expect(age(5).unit, BlameAgeUnit.now);
      expect(age(60), (unit: BlameAgeUnit.minutes, count: 1));
      expect(age(3 * 3600), (unit: BlameAgeUnit.hours, count: 3));
      expect(age(2 * 86400), (unit: BlameAgeUnit.days, count: 2));
      expect(age(45 * 86400), (unit: BlameAgeUnit.months, count: 1));
      expect(age(800 * 86400), (unit: BlameAgeUnit.years, count: 2));
    });

    test('a time in the future reads as now', () {
      expect(age(-500).unit, BlameAgeUnit.now);
    });
  });
}
