import 'package:flutter_test/flutter_test.dart';
import 'package:godothub/logic/git_features.dart';
import 'package:godothub/state/settings.dart';

void main() {
  test('every GitFeature maps to a distinct field', () {
    for (final f in GitFeature.values) {
      final flipped = gitFeatureSet(defaultSettings, f, !gitFeatureOn(defaultSettings, f));
      for (final other in GitFeature.values) {
        expect(
          gitFeatureOn(flipped, other),
          other == f ? !gitFeatureOn(defaultSettings, other) : gitFeatureOn(defaultSettings, other),
          reason: '$f vs $other',
        );
      }
    }
  });

  test('defaults: all on except precommitCheck and the opt-in autoFetch', () {
    const off = {GitFeature.precommitCheck, GitFeature.autoFetch};
    for (final f in GitFeature.values) {
      expect(gitFeatureOn(defaultSettings, f), !off.contains(f), reason: '$f');
    }
    expect(defaultSettings.gitPrecommitCommand, '');
  });

  test('gitFeatureSet round-trips through copySettings', () {
    for (final f in GitFeature.values) {
      final off = gitFeatureSet(defaultSettings, f, false);
      expect(gitFeatureOn(off, f), isFalse, reason: '$f');
      expect(gitFeatureOn(gitFeatureSet(off, f, true), f), isTrue, reason: '$f');
    }
  });
}
