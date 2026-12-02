import 'package:flutter_test/flutter_test.dart';
import 'package:godothub/rebrand/rebrand.dart';
import 'package:godothub/src/ui_prefs.dart';

void main() {
  group('seen flag', () {
    test('shows until marked seen, and reset brings it back', () {
      final prefs = UiPrefsStore(MemoryUiPrefsBackend());
      expect(shouldShowRebrand(prefs), isTrue);
      markRebrandSeen(prefs);
      expect(shouldShowRebrand(prefs), isFalse);
      expect(prefs.getItem(Rebrand.seenKey), '1');
      resetRebrandSeen(prefs);
      expect(shouldShowRebrand(prefs), isTrue);
    });

    test('is stored per install, not per session', () {
      final first = UiPrefsStore(MemoryUiPrefsBackend());
      markRebrandSeen(first);
      expect(shouldShowRebrand(UiPrefsStore(MemoryUiPrefsBackend())), isTrue);
    });
  });

}
