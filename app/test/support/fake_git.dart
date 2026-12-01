import 'dart:async';

import 'package:godothub/src/rust/api/types.dart';

import 'fake_rust.dart';

class FakeGitRepo {
  FakeGitRepo({
    this.files = const [],
    this.remotes = const [],
    this.branches = const [GitBranchInfo(name: 'main', isCurrent: true, hasUpstream: true)],
    this.commits = const [],
    this.stashes = const [],
    this.worktrees = const [],
    this.auth = const GitAuthState(pats: []),
    this.protectedBranch = false,
    this.merging = false,
    this.conflicts = const [],
    this.reflog = const [],
    this.snapshots = const [],
    this.tags = const [],
    this.mergeResult = const MergeResult(state: MergeState.clean, conflicts: []),
    this.sequenceResult = const MergeResult(state: MergeState.clean, conflicts: []),
    this.identity = const GitIdentity(name: 'Ryko', email: 'ryko@example.com'),
    GitAheadBehind? aheadBehind,
  }) : aheadBehind = aheadBehind ?? GitAheadBehind(ahead: BigInt.zero, behind: BigInt.zero);

  List<GitChangedFile> files;
  List<GitRemoteInfo> remotes;
  List<GitBranchInfo> branches;
  List<GitLogEntry> commits;
  List<GitStashEntry> stashes;
  List<GitWorktree> worktrees;
  GitAuthState auth;
  bool protectedBranch;
  bool merging;
  List<String> conflicts;

  /// The history of actions, newest first. Commits add to it and a push makes its newest entry irreversible.
  List<ReflogEntry> reflog;

  /// The saved discard snapshots the history sheet lists.
  List<DiscardSnapshot> snapshots;

  /// The tags, newest first.
  List<TagInfo> tags;

  /// What the next merge reports. A conflicting merge also turns `merging` on, like git does.
  MergeResult mergeResult;

  /// What the next revert or cherry-pick reports. A conflicting one also leaves the matching operation in progress.
  MergeResult sequenceResult;

  /// The half-done operation `operationState` reports. Null derives it from `merging` (a merge) or none.
  OperationState? operation;

  void _clearOperation() {
    operation = null;
    merging = false;
    conflicts = const [];
  }

  /// The snapshot id a hard reset hands back; empty means nothing was saved.
  String resetSnapshotId = '';

  /// Commits that are not in the current branch's history, so `resetTargetIsAncestor` says false for them.
  final Set<String> notAncestors = {};

  /// When set, the next abort / continue throws it first, the way the core does when the state already changed. The
  /// state is cleared too when [failureClearsOperation] is true (it finished or was aborted elsewhere).
  String? abortError;
  String? continueError;
  bool failureClearsOperation = false;

  /// The patterns added to an ignore list, as `scope:pattern`.
  final List<String> ignored = [];

  /// The identity git would commit with. Set via the identity handlers.
  GitIdentity identity;

  /// The URLs remotes were added or re-pointed to; any other remote shows `https://example.invalid/<name>.git`.
  final Map<String, String> remoteUrls = {};

  /// The id the next safe discard hands back; empty means nothing was saved.
  String nextSnapshotId = 'snap1';
  GitAheadBehind aheadBehind;
  GitDiffResult diff = const GitDiffResult(hunks: []);

  /// The staged side of the diff (what `fileDiffSide(staged: true)` returns); null serves [diff] for both sides.
  GitDiffResult? stagedDiff;

  /// Which side each `fileDiffSide` call asked for, as `staged:<file>` or `unstaged:<file>`.
  final List<String> diffSides = [];

  /// The patches `stagePatch` received, in order, and a hook that lets a test change [files] and [diff] the way git would.
  final List<String> patches = [];
  void Function(String patch, bool reverse)? onStagePatch;

  /// When set, the next `stagePatch` calls fail with this message.
  String? patchError;

  /// While set, `stagePatch` / `fileDiffSide` wait for it before answering, so a test can act mid-call.
  Completer<void>? patchGate;
  Completer<void>? diffSideGate;
  final List<String> calls = [];

  /// Every `worktreeAdd` as (folder, branch); a null branch asks git to check out the branch named like the folder.
  final List<(String, String?)> worktreeAdds = [];

  /// Pull requests by branch and checks by ref, as `gitPullRequestForBranch` and `gitChecksForRef` answer them. A branch or
  /// ref that is absent has none.
  final Map<String, PrInfo> pullRequests = {};
  final Map<String, ChecksSummary> checksByRef = {};

  /// While true both lookups throw, like a bridge that cannot answer.
  bool prLookupFails = false;

  /// While a branch has a gate here, its pull request lookup waits for it, so a test can answer late.
  final Map<String, Completer<void>> prGates = {};

  /// How many of the next changed-files loads fail.
  int changedFilesFailures = 0;

  /// How many of the next file diff loads fail.
  int fileDiffFailures = 0;

  /// What `commitTimes` answers per hash. A commit of [commits] without an entry gets a default time, newest first and one
  /// minute apart, and its own parents; any other hash is not found.
  Map<String, CommitTime> commitTimeOverrides = {};
  final List<List<String>> commitTimeCalls = [];

  /// What the core reports as the project's tracked time (default: none), and the project paths it was asked about.
  ProjectTimeSessions timeSessions = const ProjectTimeSessions(sessions: [], daily: []);
  final List<String> timeSessionCalls = [];

  List<CommitTime> _commitTimes(List<String> hashes) {
    final out = <CommitTime>[];
    for (final hash in hashes) {
      final given = commitTimeOverrides[hash];
      if (given != null) {
        out.add(given);
        continue;
      }
      final index = commits.indexWhere((c) => c.hash == hash);
      if (index >= 0) out.add(CommitTime(hash: hash, timestamp: 1700000000 - index * 60, parents: commits[index].parents));
    }
    return out;
  }

  /// What `sceneDiff` answers per file (default: an empty diff), and the calls it got as `<file>:<revA>..<revB>`.
  Map<String, SceneDiff> sceneDiffs = {};
  List<String> sceneCalls = [];

  /// What `blobAt` answers as `<file>:<rev>` (default: the file is absent), and the calls it got.
  Map<String, BlobInfo> blobs = {};
  List<String> blobCalls = [];

  /// What `largeStaged` answers, and the thresholds it was asked for.
  List<LargeStagedFile> largeStaged = [];
  List<BigInt> largeCalls = [];

  /// What `largePending` (nothing staged, Commit stages all) answers, and the thresholds it was asked for.
  List<LargeStagedFile> largePending = [];
  List<BigInt> pendingCalls = [];

  /// What `sceneMergePreview` answers per file, and the resolutions `sceneMergeApply` got per file. An apply that
  /// succeeds takes the file out of the conflicts (the real one stages it); [sceneMergeError] makes it fail first.
  Map<String, SceneMerge> sceneMerges = {};
  Map<String, List<Resolution>> sceneMergeApplied = {};
  String? sceneMergeError;

  /// The version snapshots `upgradeSnapshots` lists, what the next `snapshotForUpgrade` answers (null builds a fresh one, a
  /// skipped one for a non-git project when [snapshotSkipped] is set) and `rollbackUpgrade` answers. [snapshotError] and
  /// [rollbackError] make the next call throw. Calls are recorded as `snapshot-upgrade:<from>:<to>` and `rollback-upgrade:<id>`.
  List<SnapshotInfo> upgradeSnapshots = [];
  SnapshotInfo? snapshotResult;
  bool snapshotSkipped = false;
  String? snapshotError;
  RollbackResult rollbackResult = const RollbackResult(safetySnapshotId: 'safety1', dirtyRestored: false, note: '');
  String? rollbackError;

  /// What `runPrecommit` answers (default: passes), the `<command>|<timeoutSecs>` of each call, a gate that holds the answer,
  /// and a message that makes it throw.
  PrecommitResult precommitResult = const PrecommitResult(
    ok: true,
    exitCode: 0,
    outputTail: '',
    truncated: false,
    timedOut: false,
    error: '',
  );
  final List<String> precommitCalls = [];
  Completer<void>? precommitGate;
  String? precommitError;

  /// What `blame` answers per file (default: no ranges), the `<file>:<rev>` of each call, and a message that makes it throw.
  Map<String, List<BlameRange>> blames = {};
  final List<String> blameCalls = [];
  String? blameError;

  /// What the next rebase reports. A conflicting one leaves the repository rebasing (like a conflicting cherry-pick); continue
  /// and skip finish it with [rebaseFinish]. [rebaseError] makes the next rebase throw (for example the dirty-tree refusal).
  MergeResult rebaseResult = const MergeResult(state: MergeState.clean, conflicts: []);
  MergeResult rebaseFinish = const MergeResult(state: MergeState.clean, conflicts: []);
  String? rebaseError;

  /// The next rebase finishes but its auto-stash conflicts when it is put back: the files conflict, nothing is rebasing.
  bool rebaseStashConflict = false;
  RebaseProgress? rebaseProgressValue;

  /// What `logRefs` answers.
  List<RefLabel> refs = [];

  /// How many of the next log loads fail.
  int logFailures = 0;

  /// When set, commits and pushes fail with this git message.
  String? commitError;

  /// Opt in: stage, unstage and commit change what [files] returns, like a real index. A commit with nothing staged fails.
  /// Off (the default) leaves [files] as given and every handler only records its call.
  bool simulateIndex = false;

  /// With [simulateIndex]: the 1-based number of the commit that fails with [commitFailMessage] (the others succeed).
  int? failCommitAt;
  String commitFailMessage = 'pre-commit hook failed';

  /// With [simulateIndex]: the file paths each successful commit contained, in order.
  final List<List<String>> commitFiles = [];

  final Set<String> _indexed = {};
  var _commitNumber = 0;

  static List<String> _halves(GitChangedFile f) => f.status.contains('R') ? f.path.split(' -> ') : [f.path];

  Iterable<GitChangedFile> _matching(String path) => files.where((f) => path == '.' || _halves(f).contains(path));

  List<GitChangedFile> _indexView() {
    if (_indexed.isEmpty && !_seeded) {
      _seeded = true;
      for (final f in files) {
        if (f.status.isNotEmpty && f.status[0] != ' ' && f.status[0] != '?') _indexed.add(f.path);
      }
    }
    return [
      for (final f in files)
        if (_indexed.contains(f.path))
          f.status[0] == ' ' || f.status[0] == '?' ? GitChangedFile(path: f.path, status: f.status == '??' ? 'A ' : 'M ') : f
        else if (f.status[0] != ' ' && f.status[0] != '?' && f.status[0] != 'R')
          GitChangedFile(path: f.path, status: f.status[0] == 'A' ? '??' : ' ${f.status[0]}')
        else
          f,
    ];
  }

  bool _seeded = false;
  String? pushError;

  static ReflogEntry reflogEntry(
    int n, {
    ReflogAction action = ReflogAction.commit,
    String message = 'a commit',
    bool reversible = false,
    int timestamp = 1790000000,
  }) => ReflogEntry(
    id: 'HEAD@{$n}',
    hash: 'h$n'.padRight(40, '0'),
    action: action,
    message: message,
    timestamp: timestamp,
    reversible: reversible,
  );

  void _pushReflog(String message, {ReflogAction action = ReflogAction.commit}) {
    reflog = [
      reflogEntry(0, message: message, action: action, reversible: true),
      for (var i = 0; i < reflog.length; i++)
        ReflogEntry(
          id: 'HEAD@{${i + 1}}',
          hash: reflog[i].hash,
          action: reflog[i].action,
          message: reflog[i].message,
          timestamp: reflog[i].timestamp,
          reversible: false,
        ),
    ];
  }

  static List<GitChangedFile> manyFiles(int count, {String status = ' M'}) => [
    for (var i = 0; i < count; i++) GitChangedFile(path: 'file_${i.toString().padLeft(4, '0')}.gd', status: status),
  ];

  MergeResult _sequence(OperationState state, ReflogAction action, String message) {
    if (sequenceResult.state == MergeState.conflicts) {
      operation = state;
      merging = true;
      conflicts = sequenceResult.conflicts;
    } else if (sequenceResult.state == MergeState.clean) {
      _pushReflog(message, action: action);
    }
    return sequenceResult;
  }

  void install(FakeRustApi rust) {
    Future<void> record(String call) async => calls.add(call);
    rust
      ..on('crateApiWatcherStartGitFsWatcher', ({required String path}) => record('watch'))
      ..on('crateApiWatcherStopGitFsWatcher', () => record('unwatch'))
      ..on('crateApiGitAuthGetGitAuthState', () async => auth)
      ..on('crateApiGitAuthDisconnectGitAuth', ({required String provider}) => record('disconnect:$provider'))
      ..on('crateApiGitAuthGitBranchProtection', ({required String path}) async => protectedBranch)
      ..on('crateApiGitAuthGitPullRequestForBranch', ({required String path, required String branch}) async {
        calls.add('pr:$branch');
        final found = pullRequests[branch];
        await prGates[branch]?.future;
        if (prLookupFails) throw 'offline';
        return found;
      })
      ..on('crateApiGitAuthGitChecksForRef', ({required String path, required String gitRef}) async {
        calls.add('checks:$gitRef');
        if (prLookupFails) throw 'offline';
        return checksByRef[gitRef] ?? const ChecksSummary(state: CheckState.none, passed: 0, failed: 0, pending: 0, url: '');
      })
      ..on('crateApiGitGitChangedFiles', ({required String path}) async {
        if (changedFilesFailures > 0) {
          changedFilesFailures--;
          throw 'cannot read the index';
        }
        return simulateIndex ? _indexView() : files;
      })
      ..on('crateApiGitGitListRemotes', ({required String path}) async => remotes)
      ..on('crateApiGitGitListBranches', ({required String path}) async => branches)
      ..on('crateApiGitGitLogEntries', ({required String path}) async {
        if (logFailures > 0) {
          logFailures--;
          throw 'cannot read the log';
        }
        return commits;
      })
      ..on('crateApiGitGitCommitTimes', ({required String path, required List<String> hashes}) async {
        commitTimeCalls.add(hashes);
        return _commitTimes(hashes);
      })
      ..on('crateApiTimeStatsGetProjectTimeSessions', ({required String projectPath}) async {
        timeSessionCalls.add(projectPath);
        return timeSessions;
      })
      ..on('crateApiGitGitStashList', ({required String path}) async => stashes)
      ..on('crateApiGitGitAheadBehind', ({required String path}) async => aheadBehind)
      ..on('crateApiGitGitIsMerging', ({required String path}) async => merging)
      ..on(
        'crateApiGitGitOperationState',
        ({required String path}) async => operation ?? (merging ? OperationState.merging : OperationState.idle),
      )
      ..on('crateApiGitGitMergeConflictFiles', ({required String path}) async => conflicts)
      ..on('crateApiGitGitWorktreeList', ({required String path}) async => worktrees)
      ..on('crateApiGitGitStageFile', ({required String path, required String filePath}) async {
        calls.add('stage:$filePath');
        if (simulateIndex) {
          _indexView();
          _indexed.addAll(_matching(filePath).map((f) => f.path));
        }
      })
      ..on('crateApiGitGitUnstageFile', ({required String path, required String filePath}) async {
        calls.add('unstage:$filePath');
        if (simulateIndex) {
          _indexView();
          _indexed.removeAll(_matching(filePath).map((f) => f.path));
        }
      })
      ..on('crateApiGitGitDiscardFile', ({required String path, required String filePath}) => record('discard:$filePath'))
      ..on('crateApiGitGitDiscardSafe', ({required String path, required List<String> files}) async {
        calls.add('discard-safe:${files.join(',')}');
        return SafeDiscardResult(snapshotId: nextSnapshotId, discarded: files);
      })
      ..on('crateApiGitGitRestoreSnapshot', ({required String path, required String id}) async {
        calls.add('restore:$id');
        return <String>[];
      })
      ..on('crateApiGitGitDiscardSnapshots', ({required String path}) async {
        calls.add('snapshots');
        return snapshots;
      })
      ..on('crateApiGitGitDiscardChanges', ({required String path, required bool removeUntracked}) => record('discard-all'))
      ..on('crateApiGitGitCommit', ({required String path, required String message, required bool amend}) async {
        if (commitError != null) throw commitError!;
        if (simulateIndex) {
          _indexView();
          _commitNumber++;
          if (_commitNumber == failCommitAt) throw commitFailMessage;
          if (_indexed.isEmpty) throw 'nothing to commit';
          commitFiles.add([
            for (final f in files)
              if (_indexed.contains(f.path)) f.path,
          ]);
          files = [
            for (final f in files)
              if (!_indexed.contains(f.path)) f,
          ];
          _indexed.clear();
        }
        calls.add('commit:$message');
        _pushReflog(message.split('\n').first);
        return 'abc1234';
      })
      ..on('crateApiGitGitCreateBranch', ({required String path, required String name}) => record('create:$name'))
      ..on('crateApiGitGitSwitchBranch', ({required String path, required String name}) async {
        calls.add('switch:$name');
        branches = [
          for (final b in branches) GitBranchInfo(name: b.name, isCurrent: b.name == name, hasUpstream: b.hasUpstream),
          if (!branches.any((b) => b.name == name)) GitBranchInfo(name: name, isCurrent: true, hasUpstream: false),
        ];
      })
      ..on('crateApiGitGitDeleteBranch', ({required String path, required String name}) => record('delete:$name'))
      ..on('crateApiGitGitBranchPublish', ({required String path, required String name}) => record('publish:$name'))
      ..on('crateApiGitGitPush', ({required String path, bool? force}) async {
        if (pushError != null) throw pushError!;
        calls.add(force == true ? 'push-force' : 'push');
        if (reflog.isNotEmpty) {
          final top = reflog.first;
          reflog = [
            ReflogEntry(id: top.id, hash: top.hash, action: top.action, message: top.message, timestamp: top.timestamp, reversible: false),
            ...reflog.skip(1),
          ];
        }
        return '';
      })
      ..on('crateApiGitGitPull', ({required String path}) async {
        calls.add('pull');
        return '';
      })
      ..on('crateApiGitGitFetch', ({required String path}) async {
        calls.add('fetch');
        return '';
      })
      ..on('crateApiGitGitStashPush', ({required String path, List<String>? paths}) async {
        calls.add('stash');
        return '';
      })
      ..on('crateApiGitGitStashApply', ({required String path, required BigInt index}) => record('apply:$index'))
      ..on('crateApiGitGitStashPop', ({required String path, required BigInt index}) => record('pop:$index'))
      ..on('crateApiGitGitStashDrop', ({required String path, required BigInt index}) => record('drop:$index'))
      ..on('crateApiGitGitStashShow', ({required String path, required BigInt index}) async => diff)
      ..on('crateApiGitGitFileDiff', ({required String path, required String filePath}) async {
        calls.add('diff:$filePath');
        if (fileDiffFailures > 0) {
          fileDiffFailures--;
          throw 'cannot read the diff';
        }
        return diff;
      })
      ..on('crateApiGitGitSceneDiff', ({required String path, required String file, required String revA, required String revB}) async {
        sceneCalls.add('$file:$revA..$revB');
        return sceneDiffs[file] ?? const SceneDiff(nodes: [], resources: [], connections: []);
      })
      ..on('crateApiGitGitBlobAt', ({required String path, required String file, required String rev}) async {
        blobCalls.add('$file:$rev');
        return blobs['$file:$rev'] ?? BlobInfo(size: BigInt.zero, exists: false, isLfsPointer: false);
      })
      ..on('crateApiGitGitLargeStaged', ({required String path, required BigInt threshold}) async {
        largeCalls.add(threshold);
        return largeStaged;
      })
      ..on('crateApiGitGitLargePending', ({required String path, required BigInt threshold}) async {
        pendingCalls.add(threshold);
        return largePending;
      })
      ..on('crateApiGitGitSceneMergePreview', ({required String path, required String file}) async {
        return sceneMerges[file] ?? const SceneMerge(autoResolved: [], autoResources: [], autoConnections: [], conflicts: []);
      })
      ..on('crateApiGitGitSceneMergeApply', ({required String path, required String file, required List<Resolution> resolutions}) async {
        final error = sceneMergeError;
        if (error != null) throw error;
        sceneMergeApplied[file] = resolutions;
        conflicts = [
          for (final c in conflicts)
            if (c != file) c,
        ];
        files = [
          for (final f in files)
            if (f.path != file) f,
        ];
      })
      ..on('crateApiGitGitFileDiffSide', ({required String path, required String filePath, required bool staged}) async {
        calls.add('diff:$filePath');
        diffSides.add('${staged ? 'staged' : 'unstaged'}:$filePath');
        await diffSideGate?.future;
        if (fileDiffFailures > 0) {
          fileDiffFailures--;
          throw 'cannot read the diff';
        }
        return staged ? (stagedDiff ?? diff) : diff;
      })
      ..on('crateApiGitGitStagePatch', ({required String path, required String patch, required bool reverse}) async {
        calls.add('patch:${reverse ? 'reverse' : 'forward'}');
        patches.add(patch);
        await patchGate?.future;
        final error = patchError;
        if (error != null) throw error;
        onStagePatch?.call(patch, reverse);
      })
      ..on('crateApiGitGitReflog', ({required String path, required int limit}) async {
        calls.add('reflog');
        return reflog.take(limit).toList();
      })
      ..on('crateApiGitGitUndo', ({required String path, required String entryId, required String expectedHash}) async {
        calls.add('undo:$entryId');
        if (reflog.firstOrNull?.hash != expectedHash) throw 'The history changed, nothing was undone.';
        final undone = reflog.first;
        reflog = [
          for (var i = 1; i < reflog.length; i++)
            ReflogEntry(
              id: 'HEAD@{${i - 1}}',
              hash: reflog[i].hash,
              action: reflog[i].action,
              message: reflog[i].message,
              timestamp: reflog[i].timestamp,
              reversible: false,
            ),
        ];
        if (commits.isNotEmpty) commits = commits.skip(1).toList();
        return UndoResult(hash: reflog.firstOrNull?.hash ?? '', action: undone.action);
      })
      ..on('crateApiGitGitMerge', ({required String path, required String branch, required MergeStrategy strategy}) async {
        calls.add('merge:$branch:${strategy.name}');
        if (mergeResult.state == MergeState.conflicts && strategy != MergeStrategy.squash) {
          merging = true;
          conflicts = mergeResult.conflicts;
        } else if (mergeResult.state == MergeState.clean && strategy != MergeStrategy.squash) {
          reflog = [
            reflogEntry(0, action: ReflogAction.merge, message: 'merge $branch', reversible: true),
            for (var i = 0; i < reflog.length; i++)
              ReflogEntry(
                id: 'HEAD@{${i + 1}}',
                hash: reflog[i].hash,
                action: reflog[i].action,
                message: reflog[i].message,
                timestamp: reflog[i].timestamp,
                reversible: false,
              ),
          ];
        }
        return mergeResult;
      })
      ..on('crateApiGitGitReset', ({required String path, required String target, required ResetMode mode}) async {
        calls.add('reset:${mode.name}:$target');
        _pushReflog('moving to $target', action: ReflogAction.reset);
        return ResetResult(hash: target, snapshotId: mode == ResetMode.hard ? resetSnapshotId : '');
      })
      ..on('crateApiGitGitResetTargetIsAncestor', ({required String path, required String target}) async {
        calls.add('is-ancestor:$target');
        return !notAncestors.contains(target);
      })
      ..on('crateApiGitGitRevert', ({required String path, required String hash}) async {
        calls.add('revert:$hash');
        return _sequence(OperationState.reverting, ReflogAction.revert, 'Revert $hash');
      })
      ..on('crateApiGitGitCherryPick', ({required String path, required List<String> hashes}) async {
        calls.add('cherry-pick:${hashes.join(',')}');
        return _sequence(OperationState.cherryPicking, ReflogAction.cherryPick, 'pick ${hashes.join(',')}');
      })
      ..on('crateApiGitGitOperationContinue', ({required String path}) async {
        calls.add('operation-continue');
        if (continueError case final error?) {
          continueError = null;
          if (failureClearsOperation) _clearOperation();
          throw error;
        }
        operation = null;
        merging = false;
        conflicts = const [];
        return const MergeResult(state: MergeState.clean, conflicts: []);
      })
      ..on('crateApiGitGitOperationAbort', ({required String path}) async {
        calls.add('operation-abort');
        if (abortError case final error?) {
          abortError = null;
          if (failureClearsOperation) _clearOperation();
          throw error;
        }
        operation = null;
        merging = false;
        conflicts = const [];
      })
      ..on('crateApiGitGitIgnoreAdd', ({required String path, required String pattern, required IgnoreScope scope}) async {
        calls.add('ignore:${scope.name}:$pattern');
        final entry = '${scope.name}:$pattern';
        final added = !ignored.contains(entry);
        if (added) ignored.add(entry);
        return IgnoreResult(added: added, pattern: pattern, file: '.gitignore');
      })
      ..on('crateApiGitGitIdentityGet', ({required String path, required IdentityScope scope}) async => identity)
      ..on('crateApiGitGitIdentitySet', ({
        required String path,
        required IdentityScope scope,
        required String name,
        required String email,
      }) async {
        calls.add('identity-set:${scope.name}:$name:$email');
        identity = GitIdentity(name: name, email: email);
      })
      ..on('crateApiGitGitSnapshotForUpgrade', ({required String path, required String from, required String to}) async {
        calls.add('snapshot-upgrade:$from:$to');
        if (snapshotError case final error?) throw error;
        final info =
            snapshotResult ??
            (snapshotSkipped
                ? SnapshotInfo(
                    skipped: true,
                    reason: 'This project is not a git repository.',
                    id: '',
                    fromVersion: from,
                    toVersion: to,
                    commit: '',
                    timestamp: 0,
                    hadChanges: false,
                    dirtySnapshotId: '',
                  )
                : SnapshotInfo(
                    skipped: false,
                    reason: '',
                    id: 'godothub/pre-$to-20261202-1530',
                    fromVersion: from,
                    toVersion: to,
                    commit: 'c0ffee'.padRight(40, '0'),
                    timestamp: 1790000000,
                    hadChanges: false,
                    dirtySnapshotId: '',
                  ));
        if (!info.skipped) upgradeSnapshots = [info, ...upgradeSnapshots];
        return info;
      })
      ..on('crateApiGitGitListUpgradeSnapshots', ({required String path}) async => upgradeSnapshots)
      ..on('crateApiGitGitRollbackUpgrade', ({required String path, required String snapshotId}) async {
        calls.add('rollback-upgrade:$snapshotId');
        if (rollbackError case final error?) throw error;
        return rollbackResult;
      })
      ..on('crateApiGitRunPrecommit', ({required String path, required String command, required int timeoutSecs}) async {
        precommitCalls.add('$command|$timeoutSecs');
        await precommitGate?.future;
        if (precommitError case final error?) throw error;
        return precommitResult;
      })
      ..on('crateApiGitGitBlame', ({required String path, required String file, required String rev}) async {
        blameCalls.add('$file:$rev');
        if (blameError case final error?) throw error;
        return blames[file] ?? <BlameRange>[];
      })
      ..on('crateApiGitGitRebase', ({required String path, required String onto, required bool autostash}) async {
        calls.add('rebase:$onto:${autostash ? 'autostash' : 'plain'}');
        if (rebaseError case final error?) {
          rebaseError = null;
          throw error;
        }
        if (rebaseStashConflict) {
          rebaseStashConflict = false;
          conflicts = rebaseResult.conflicts;
          return rebaseResult;
        }
        if (rebaseResult.state == MergeState.conflicts) {
          operation = OperationState.rebasing;
          merging = true;
          conflicts = rebaseResult.conflicts;
        } else if (rebaseResult.state == MergeState.clean) {
          _pushReflog('rebase onto $onto', action: ReflogAction.rebase);
        }
        return rebaseResult;
      })
      ..on('crateApiGitGitRebaseContinue', ({required String path}) async {
        calls.add('rebase-continue');
        if (continueError case final error?) {
          continueError = null;
          if (failureClearsOperation) _clearOperation();
          throw error;
        }
        if (rebaseFinish.state != MergeState.conflicts) _clearOperation();
        return rebaseFinish;
      })
      ..on('crateApiGitGitRebaseSkip', ({required String path}) async {
        calls.add('rebase-skip');
        if (rebaseFinish.state != MergeState.conflicts) _clearOperation();
        return rebaseFinish;
      })
      ..on('crateApiGitGitRebaseAbort', ({required String path}) async {
        calls.add('rebase-abort');
        if (abortError case final error?) {
          abortError = null;
          if (failureClearsOperation) _clearOperation();
          throw error;
        }
        _clearOperation();
      })
      ..on(
        'crateApiGitGitRebaseProgress',
        ({required String path}) async => operation == OperationState.rebasing ? rebaseProgressValue : null,
      )
      ..on('crateApiGitGitLogRefs', ({required String path}) async => refs)
      ..on('crateApiGitGitListTags', ({required String path}) async => tags)
      ..on('crateApiGitGitCreateTag', ({required String path, required String name, required String target, String? message}) async {
        calls.add('tag:$name:${message ?? ''}');
        if (tags.any((t) => t.name == name)) throw 'A tag named $name already exists.';
        tags = [
          TagInfo(
            name: name,
            target: 'c0ffee'.padRight(40, '0'),
            annotated: message != null && message.trim().isNotEmpty,
            message: message ?? '',
            timestamp: 1790000000 + tags.length,
          ),
          ...tags,
        ];
      })
      ..on('crateApiGitGitDeleteTag', ({required String path, required String name}) async {
        calls.add('tag-delete:$name');
        tags = [
          for (final t in tags)
            if (t.name != name) t,
        ];
      })
      ..on(
        'crateApiGitGitPushTag',
        ({required String path, required String remote, required String name}) => record('tag-push:$remote:$name'),
      )
      ..on(
        'crateApiGitGitDeleteRemoteTag',
        ({required String path, required String remote, required String name}) => record('tag-delete-remote:$remote:$name'),
      )
      ..on('crateApiGitGitRemoteDetails', ({required String path}) async {
        return [
          for (final r in remotes)
            RemoteDetail(name: r.name, url: remoteUrls[r.name] ?? 'https://example.invalid/${r.name}.git', pushUrl: ''),
        ];
      })
      ..on('crateApiGitGitRemoteAdd', ({required String path, required String name, required String url}) async {
        calls.add('remote-add:$name:$url');
        if (remotes.any((r) => r.name == name)) throw 'A remote named $name already exists.';
        remoteUrls[name] = url;
        remotes = [...remotes, GitRemoteInfo(name: name, webUrl: url, repoName: name)];
      })
      ..on('crateApiGitGitRemoteRemove', ({required String path, required String name}) async {
        calls.add('remote-remove:$name');
        remotes = [
          for (final r in remotes)
            if (r.name != name) r,
        ];
      })
      ..on('crateApiGitGitRemoteRename', ({required String path, required String old, required String new_}) async {
        calls.add('remote-rename:$old:$new_');
        if (remotes.any((r) => r.name == new_)) throw 'A remote named $new_ already exists.';
        remotes = [for (final r in remotes) r.name == old ? GitRemoteInfo(name: new_, webUrl: r.webUrl, repoName: r.repoName) : r];
        final url = remoteUrls.remove(old);
        if (url != null) remoteUrls[new_] = url;
      })
      ..on('crateApiGitGitRemoteSetUrl', ({required String path, required String name, required String url}) async {
        calls.add('remote-url:$name:$url');
        remoteUrls[name] = url;
      })
      ..on('crateApiGitGitUndoCommit', ({required String path}) => record('undo-commit'))
      ..on('crateApiGitGitUndoPull', ({required String path}) => record('undo-pull'))
      ..on('crateApiGitGitAbortMerge', ({required String path}) => record('abort-merge'))
      ..on('crateApiGitGitResolveConflictOurs', ({required String path, required String filePath}) => record('ours:$filePath'))
      ..on('crateApiGitGitResolveConflictTheirs', ({required String path, required String filePath}) => record('theirs:$filePath'))
      ..on('crateApiGitGitResolveConflictManual', ({required String path, required String filePath}) => record('manual:$filePath'))
      ..on('crateApiGitGitWorktreeAdd', ({required String path, required String worktreePath, String? branch}) {
        worktreeAdds.add((worktreePath, branch));
        return record('wt-add:$worktreePath');
      })
      ..on(
        'crateApiGitGitWorktreeRemove',
        ({required String path, required String worktreePath, bool? force}) => record('wt-remove:$worktreePath'),
      )
      ..on('crateApiGitGitWorktreeSwitch', ({required String path, required String worktreePath}) => record('wt-switch:$worktreePath'))
      ..on('crateApiGitAuthGitOpenPullRequest', ({
        required String path,
        required String branch,
        required String base,
        required String title,
      }) async {
        calls.add('pr:$branch->$base:$title');
        return 'https://example.invalid/pr';
      });
  }
}
