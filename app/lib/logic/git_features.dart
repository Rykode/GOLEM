import '../src/rust/api/types.dart';
import 'settings_copy.dart';

/// Every on/off switch for a git feature. One entry per `AppSettings.git*` bool.
enum GitFeature {
  autoFetch,
  undo,
  safeDiscard,
  splitSuggestions,
  prStatus,
  hygieneChecks,
  assetPreview,
  versionSnapshot,
  playtimeLinks,
  worktreeBranches,
  precommitCheck,
  sceneDiff,
  sceneMerge,
}

bool gitFeatureOn(AppSettings s, GitFeature f) => switch (f) {
  GitFeature.autoFetch => s.gitAutoFetch,
  GitFeature.undo => s.gitUndo,
  GitFeature.safeDiscard => s.gitSafeDiscard,
  GitFeature.splitSuggestions => s.gitSplitSuggestions,
  GitFeature.prStatus => s.gitPrStatus,
  GitFeature.hygieneChecks => s.gitHygieneChecks,
  GitFeature.assetPreview => s.gitAssetPreview,
  GitFeature.versionSnapshot => s.gitVersionSnapshot,
  GitFeature.playtimeLinks => s.gitPlaytimeLinks,
  GitFeature.worktreeBranches => s.gitWorktreeBranches,
  GitFeature.precommitCheck => s.gitPrecommitCheck,
  GitFeature.sceneDiff => s.gitSceneDiff,
  GitFeature.sceneMerge => s.gitSceneMerge,
};

AppSettings gitFeatureSet(AppSettings s, GitFeature f, bool on) => switch (f) {
  GitFeature.autoFetch => copySettings(s, gitAutoFetch: on),
  GitFeature.undo => copySettings(s, gitUndo: on),
  GitFeature.safeDiscard => copySettings(s, gitSafeDiscard: on),
  GitFeature.splitSuggestions => copySettings(s, gitSplitSuggestions: on),
  GitFeature.prStatus => copySettings(s, gitPrStatus: on),
  GitFeature.hygieneChecks => copySettings(s, gitHygieneChecks: on),
  GitFeature.assetPreview => copySettings(s, gitAssetPreview: on),
  GitFeature.versionSnapshot => copySettings(s, gitVersionSnapshot: on),
  GitFeature.playtimeLinks => copySettings(s, gitPlaytimeLinks: on),
  GitFeature.worktreeBranches => copySettings(s, gitWorktreeBranches: on),
  GitFeature.precommitCheck => copySettings(s, gitPrecommitCheck: on),
  GitFeature.sceneDiff => copySettings(s, gitSceneDiff: on),
  GitFeature.sceneMerge => copySettings(s, gitSceneMerge: on),
};
