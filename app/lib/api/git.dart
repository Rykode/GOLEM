import '../src/rust/api/git.dart' as rust;
import '../src/rust/api/types.dart';
import '../src/rust/api/watcher.dart' as watcher;

abstract final class GitApi {
  static Future<GitStatus> status(String path) => rust.getGitStatus(path: path);

  static Future<Map<String, GitStatus>> batchStatus(List<String> paths) => rust.batchGitStatus(paths: paths);

  static Future<String> clone(String url, String dest) => rust.cloneRepo(url: url, dest: dest);

  static Future<String> pull(String path) => rust.gitPull(path: path);

  static Future<String> fetch(String path) => rust.gitFetch(path: path);

  static Future<String> push(String path, [bool? force]) => rust.gitPush(path: path, force: force ?? false);

  static Future<String> pushForce(String path) => rust.gitPush(path: path, force: true);

  static Future<List<GitLogEntry>> logEntries(String path) => rust.gitLogEntries(path: path);

  static Future<List<GitRemoteInfo>> listRemotes(String path) => rust.gitListRemotes(path: path);

  static Future<GitAheadBehind?> aheadBehind(String path) => rust.gitAheadBehind(path: path);

  static Future<GitCommitDetails> showCommit(String path, String hash) => rust.gitShowCommit(path: path, hash: hash);

  static Future<void> startFsWatcher(String path) => watcher.startGitFsWatcher(path: path);

  static Future<void> stopFsWatcher() => watcher.stopGitFsWatcher();

  static Future<List<GitBranchInfo>> listBranches(String path) => rust.gitListBranches(path: path);

  static Future<void> switchBranch(String path, String name) => rust.gitSwitchBranch(path: path, name: name);

  static Future<void> branchPublish(String path, String name) => rust.gitBranchPublish(path: path, name: name);

  static Future<void> createBranch(String path, String name) => rust.gitCreateBranch(path: path, name: name);

  static Future<void> deleteBranch(String path, String name) => rust.gitDeleteBranch(path: path, name: name);

  static Future<String> stashPush(String path, [List<String>? paths]) => rust.gitStashPush(path: path, paths: paths);

  static Future<List<GitStashEntry>> stashList(String path) => rust.gitStashList(path: path);

  static Future<void> stashApply(String path, int index) => rust.gitStashApply(path: path, index: BigInt.from(index));

  static Future<GitDiffResult> stashShow(String path, int index) => rust.gitStashShow(path: path, index: BigInt.from(index));

  static Future<void> stashPop(String path, int index) => rust.gitStashPop(path: path, index: BigInt.from(index));

  static Future<void> stashDrop(String path, int index) => rust.gitStashDrop(path: path, index: BigInt.from(index));

  static Future<List<GitChangedFile>> changedFiles(String path) => rust.gitChangedFiles(path: path);

  static Future<void> discardChanges(String path, bool removeUntracked) =>
      rust.gitDiscardChanges(path: path, removeUntracked: removeUntracked);

  static Future<void> discardFile(String path, String filePath) => rust.gitDiscardFile(path: path, filePath: filePath);

  static Future<GitInitOutcome> initProject(String path, [GitInitOptions? options]) => rust.gitInitProject(path: path, options: options);

  static Future<bool> isAvailable() => rust.gitIsAvailable();

  static Future<void> stageFile(String path, String filePath) => rust.gitStageFile(path: path, filePath: filePath);

  static Future<void> unstageFile(String path, String filePath) => rust.gitUnstageFile(path: path, filePath: filePath);

  static Future<String> commit(String path, String message, [bool? amend]) =>
      rust.gitCommit(path: path, message: message, amend: amend ?? false);

  static Future<GitDiffResult> fileDiff(String path, String filePath) => rust.gitFileDiff(path: path, filePath: filePath);

  /// One side of a file's diff, byte exact for building a patch: the working tree against the index, or (staged) the
  /// index against HEAD. Never falls back to the other side.
  static Future<GitDiffResult> fileDiffSide(String path, String filePath, {required bool staged}) =>
      rust.gitFileDiffSide(path: path, filePath: filePath, staged: staged);

  /// Scene-level diff of a `.tscn`/`.tres` between two revisions: a commit-ish, `:0` (index), `WORKTREE` (disk) or an
  /// empty string for a missing file. A file that cannot be parsed comes back with `fallbackReason`, not as an error.
  static Future<SceneDiff> sceneDiff(String path, String file, String revA, String revB) =>
      rust.gitSceneDiff(path: path, file: file, revA: revA, revB: revB);

  /// Stages the hunks and lines in a unified diff of one file, or with [reverse] unstages them.
  static Future<void> stagePatch(String path, String patch, {required bool reverse}) =>
      rust.gitStagePatch(path: path, patch: patch, reverse: reverse);

  static Future<void> undoCommit(String path) => rust.gitUndoCommit(path: path);

  static Future<void> undoPull(String path) => rust.gitUndoPull(path: path);

  static Future<List<String>> mergeConflictFiles(String path) => rust.gitMergeConflictFiles(path: path);

  static Future<void> resolveConflictOurs(String path, String filePath) => rust.gitResolveConflictOurs(path: path, filePath: filePath);

  static Future<void> resolveConflictTheirs(String path, String filePath) => rust.gitResolveConflictTheirs(path: path, filePath: filePath);

  static Future<void> resolveConflictManual(String path, String filePath) => rust.gitResolveConflictManual(path: path, filePath: filePath);

  static Future<void> abortMerge(String path) => rust.gitAbortMerge(path: path);

  static Future<bool> isMerging(String path) => rust.gitIsMerging(path: path);

  static Future<void> openTerminal(String path) => rust.openTerminal(path: path);

  static Future<List<GitWorktree>> worktreeList(String path) => rust.gitWorktreeList(path: path);

  static Future<void> worktreeSwitch(String path, String worktreePath) => rust.gitWorktreeSwitch(path: path, worktreePath: worktreePath);

  static Future<void> worktreeAdd(String path, String worktreePath, [String? branch]) =>
      rust.gitWorktreeAdd(path: path, worktreePath: worktreePath, branch: branch);

  static Future<void> worktreeRemove(String path, String worktreePath, [bool force = false]) =>
      rust.gitWorktreeRemove(path: path, worktreePath: worktreePath, force: force);

  static Future<List<ReflogEntry>> reflog(String path, [int limit = 30]) => rust.gitReflog(path: path, limit: limit);

  /// [expectedHash] is the HEAD the caller saw; the core refuses when HEAD is anywhere else.
  static Future<UndoResult> undo(String path, String entryId, String expectedHash) =>
      rust.gitUndo(path: path, entryId: entryId, expectedHash: expectedHash);

  /// Saves the files as a snapshot, then discards them. An empty [files] list means every change in the project.
  static Future<SafeDiscardResult> discardSafe(String path, List<String> files) => rust.gitDiscardSafe(path: path, files: files);

  static Future<List<String>> restoreSnapshot(String path, String id) => rust.gitRestoreSnapshot(path: path, id: id);

  static Future<List<DiscardSnapshot>> discardSnapshots(String path) => rust.gitDiscardSnapshots(path: path);

  static Future<MergeResult> merge(String path, String branch, MergeStrategy strategy) =>
      rust.gitMerge(path: path, branch: branch, strategy: strategy);

  static Future<List<TagInfo>> listTags(String path) => rust.gitListTags(path: path);

  /// An empty [target] means the current commit; a non-blank [message] makes the tag annotated.
  static Future<void> createTag(String path, String name, String target, String? message) =>
      rust.gitCreateTag(path: path, name: name, target: target, message: message);

  static Future<void> deleteTag(String path, String name) => rust.gitDeleteTag(path: path, name: name);

  static Future<void> pushTag(String path, String remote, String name) => rust.gitPushTag(path: path, remote: remote, name: name);

  static Future<void> deleteRemoteTag(String path, String remote, String name) =>
      rust.gitDeleteRemoteTag(path: path, remote: remote, name: name);

  static Future<List<RemoteDetail>> remoteDetails(String path) => rust.gitRemoteDetails(path: path);

  static Future<void> remoteAdd(String path, String name, String url) => rust.gitRemoteAdd(path: path, name: name, url: url);

  static Future<void> remoteRemove(String path, String name) => rust.gitRemoteRemove(path: path, name: name);

  static Future<void> remoteRename(String path, String name, String to) => rust.gitRemoteRename(path: path, old: name, new_: to);

  static Future<void> remoteSetUrl(String path, String name, String url) => rust.gitRemoteSetUrl(path: path, name: name, url: url);

  /// A hard reset saves the uncommitted tracked work, and untracked or ignored files the target overwrites, first;
  /// [ResetResult.snapshotId] is empty when there was none.
  static Future<ResetResult> reset(String path, String target, ResetMode mode) => rust.gitReset(path: path, target: target, mode: mode);

  /// Whether [target] is in the current branch's history (false: a reset would leave this branch's commits behind).
  static Future<bool> resetTargetIsAncestor(String path, String target) => rust.gitResetTargetIsAncestor(path: path, target: target);

  static Future<MergeResult> revert(String path, String hash) => rust.gitRevert(path: path, hash: hash);

  /// [hashes] are applied in the given order (oldest first).
  static Future<MergeResult> cherryPick(String path, List<String> hashes) => rust.gitCherryPick(path: path, hashes: hashes);

  static Future<OperationState> operationState(String path) => rust.gitOperationState(path: path);

  static Future<MergeResult> operationContinue(String path) => rust.gitOperationContinue(path: path);

  static Future<void> operationAbort(String path) => rust.gitOperationAbort(path: path);

  static Future<IgnoreResult> ignoreAdd(String path, String pattern, IgnoreScope scope) =>
      rust.gitIgnoreAdd(path: path, pattern: pattern, scope: scope);

  static Future<GitIdentity> identityGet(String path, IdentityScope scope) => rust.gitIdentityGet(path: path, scope: scope);

  static Future<void> identitySet(String path, IdentityScope scope, String name, String email) =>
      rust.gitIdentitySet(path: path, scope: scope, name: name, email: email);
}
