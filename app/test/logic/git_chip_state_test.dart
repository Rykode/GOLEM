import 'package:flutter_test/flutter_test.dart';
import 'package:godothub/logic/git_chip_state.dart';
import 'package:godothub/src/rust/api/types.dart';

GitStatus status({bool dirty = false, int? ahead, int? behind}) =>
    GitStatus(branch: 'main', hasUncommitted: dirty, isRepo: true, ahead: ahead, behind: behind);

void main() {
  group('gitChipState', () {
    test('no upstream or unknown counts is clean', () {
      expect(gitChipState(status()), GitChipState.clean);
    });

    test('in sync with an upstream is clean', () {
      expect(gitChipState(status(ahead: 0, behind: 0)), GitChipState.clean);
    });

    test('uncommitted changes', () {
      expect(gitChipState(status(dirty: true)), GitChipState.uncommitted);
    });

    test('commits to push', () {
      expect(gitChipState(status(ahead: 2, behind: 0)), GitChipState.ahead);
    });

    test('commits to pull', () {
      expect(gitChipState(status(ahead: 0, behind: 1)), GitChipState.behind);
    });

    test('ahead and behind is diverged', () {
      expect(gitChipState(status(ahead: 2, behind: 1)), GitChipState.diverged);
    });

    test('uncommitted wins over ahead, behind and diverged', () {
      expect(gitChipState(status(dirty: true, ahead: 2, behind: 0)), GitChipState.uncommitted);
      expect(gitChipState(status(dirty: true, ahead: 0, behind: 1)), GitChipState.uncommitted);
      expect(gitChipState(status(dirty: true, ahead: 2, behind: 1)), GitChipState.uncommitted);
    });
  });

  group('gitChipCounts', () {
    test('lists ahead then behind and skips zero or unknown sides', () {
      expect(gitChipCounts(status()), '');
      expect(gitChipCounts(status(ahead: 0, behind: 0)), '');
      expect(gitChipCounts(status(ahead: 2, behind: 0)), '↑2');
      expect(gitChipCounts(status(ahead: 0, behind: 1)), '↓1');
      expect(gitChipCounts(status(ahead: 2, behind: 1)), '↑2 ↓1');
      expect(gitChipCounts(status(dirty: true, ahead: 12, behind: 3)), '↑12 ↓3');
    });
  });
}
