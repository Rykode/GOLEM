import 'package:flutter_test/flutter_test.dart';
import 'package:godothub/git/git_sync.dart';
import 'package:godothub/shell/git_sidebar_overlay.dart';

GitSyncAction act({bool remote = true, bool published = true, int ahead = 0, int behind = 0}) =>
    syncActionFor(hasRemote: remote, branchPublished: published, ahead: ahead, behind: behind);

void main() {
  group('syncActionFor', () {
    test('no remote is none even when ahead', () => expect(act(remote: false, ahead: 3), GitSyncAction.none));
    test('unpublished beats ahead', () => expect(act(published: false, ahead: 2), GitSyncAction.publish));
    test('ahead and behind is sync', () => expect(act(ahead: 2, behind: 1), GitSyncAction.sync));
    test('ahead only is sync', () => expect(act(ahead: 2), GitSyncAction.sync));
    test('behind only is sync', () => expect(act(behind: 1), GitSyncAction.sync));
    test('0/0 is sync', () => expect(act(), GitSyncAction.sync));
  });

  group('GitSidebarWidth expanded', () {
    test('canExpand threshold', () {
      expect(GitSidebarWidth.canExpand(1099), isFalse);
      expect(GitSidebarWidth.canExpand(1100), isTrue);
    });
    test('clampExpanded', () {
      expect(GitSidebarWidth.clampExpanded(300, 1400), 560);
      expect(GitSidebarWidth.clampExpanded(2000, 1400), 840);
      expect(GitSidebarWidth.clampExpanded(700, 800), 560);
    });
    test('parseExpanded', () {
      expect(GitSidebarWidth.parseExpanded('abc', 1400), 760);
      expect(GitSidebarWidth.parseExpanded('900', 1400), 840);
      expect(GitSidebarWidth.parseExpanded(null, 1400), 760);
      expect(GitSidebarWidth.parseExpanded('', 1400), 760);
      expect(GitSidebarWidth.parseExpanded('0', 1400), 760);
      expect(GitSidebarWidth.parseExpanded('NaN', 1400), 760);
      expect(GitSidebarWidth.parseExpanded('900'), 900);
      expect(GitSidebarWidth.parseExpanded('100'), 560);
    });
  });
}
