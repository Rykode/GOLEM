import '../src/rust/api/types.dart';

/// What the branch chip asks for next. Uncommitted changes win over push/pull.
enum GitChipState { clean, uncommitted, ahead, behind, diverged }

GitChipState gitChipState(GitStatus status) {
  if (status.hasUncommitted) return GitChipState.uncommitted;
  final ahead = status.ahead ?? 0;
  final behind = status.behind ?? 0;
  if (ahead > 0 && behind > 0) return GitChipState.diverged;
  if (ahead > 0) return GitChipState.ahead;
  if (behind > 0) return GitChipState.behind;
  return GitChipState.clean;
}

/// `↑2 ↓1`, skipping sides that are zero or unknown.
String gitChipCounts(GitStatus status) {
  final ahead = status.ahead ?? 0;
  final behind = status.behind ?? 0;
  return [if (ahead > 0) '↑$ahead', if (behind > 0) '↓$behind'].join(' ');
}
