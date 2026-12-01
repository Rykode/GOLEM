import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/events.dart';
import '../api/git.dart';
import '../api/git_auth.dart';
import '../api/opener.dart';
import '../src/rust/api/types.dart';
import '../state/app_lifecycle.dart';
import '../state/app_signals.dart';
import '../state/git_status.dart' show refreshGitStatusSignal;

const gitAutoFetchInterval = Duration(milliseconds: 180000);

bool isStagedChange(GitChangedFile f) => f.status.isNotEmpty && f.status[0] != ' ' && f.status[0] != '?';

bool isUnstagedChange(GitChangedFile f) => f.status == '??' || (f.status.length > 1 && f.status[1] != ' ' && f.status[1] != '?');

/// Repository state and git operations for one project. Never touches UI: operations throw the git error
/// on failure and callers show it.
///
/// [busy] keys: `stage:<file>`, `unstage:<file>`, `stage-all`, `unstage-all`, `discard:<file>`, `discard-all`,
/// `stash`, `stash:apply:<i>`, `stash:pop:<i>`, `stash:drop:<i>`, `commit`, `commit-pr`, `push`, `pull`, `fetch`,
/// `sync`, `switch:<name>`, `create-branch`, `delete:<name>`, `publish:<name>`, `resolve:<kind>`, `abort-merge`,
/// `undo-commit`, `undo-pull`, `disconnect`.
class GitRepoController extends ChangeNotifier {
  GitRepoController({required this._project, this._gitStatus}) {
    _changes = AppEvents.of(AppEventKind.gitProjectChanged).listen((_) => _onRepoChanged());
  }

  Project _project;
  GitStatus? _gitStatus;
  StreamSubscription<AppEvent>? _changes;
  Timer? _autoFetch;
  bool _autoFetchEnabled = false;
  bool _disposed = false;
  int _generation = 0;
  String _protectionKey = '';

  /// Called when HEAD, the index or the project list may have changed (the sidebar's `onRefresh`).
  VoidCallback? onHeadChanged;

  /// Errors from fire-and-forget follow-ups, such as opening the pull request page.
  void Function(Object error)? onError;

  List<GitChangedFile> _files = const [];
  int _filesRevision = 0;
  bool _changesLoading = true;
  bool _changesError = false;
  List<GitRemoteInfo> _remotes = const [];
  bool _remotesLoading = true;
  List<GitBranchInfo> _branches = const [];
  bool _branchesLoading = true;
  List<GitLogEntry> _commits = const [];
  bool _commitsLoading = true;
  bool _commitsError = false;
  List<GitStashEntry> _stashes = const [];
  GitAheadBehind? _aheadBehind;
  bool _merging = false;
  List<String> _conflicts = const [];
  bool _branchProtected = false;
  GitAuthState? _auth;
  String? _busy;
  Object? _busyToken;

  List<GitChangedFile> get files => _files;

  /// Bumped every time the changed-file list is reloaded, even when it looks the same, because a file's content may differ.
  int get filesRevision => _filesRevision;
  bool get changesLoading => _changesLoading;
  bool get changesError => _changesError;
  List<GitRemoteInfo> get remotes => _remotes;
  bool get remotesLoading => _remotesLoading;
  List<GitBranchInfo> get branches => _branches;
  bool get branchesLoading => _branchesLoading;
  List<GitLogEntry> get commits => _commits;
  bool get commitsLoading => _commitsLoading;
  bool get commitsError => _commitsError;
  List<GitStashEntry> get stashes => _stashes;
  GitAheadBehind? get aheadBehind => _aheadBehind;
  bool get merging => _merging;
  List<String> get conflicts => _conflicts;
  bool get branchProtected => _branchProtected;
  GitAuthState? get auth => _auth;
  String? get busy => _busy;

  Project get project => _project;
  GitStatus? get gitStatus => _gitStatus;
  String get path => _project.path;

  GitBranchInfo? get currentBranch => _branches.where((b) => b.isCurrent).firstOrNull;

  String get currentBranchName => currentBranch?.name ?? _gitStatus?.branch ?? '…';

  /// HEAD points at a commit, not a branch.
  bool get detached => isDetachedLabel(currentBranch?.name);

  /// git lists a detached HEAD as `(HEAD detached at <hash>)`, translated into the user's language. A real branch
  /// name can never contain whitespace, so any listed name that does is that placeholder, whatever the language.
  static bool isDetachedLabel(String? name) => name != null && name.contains(RegExp(r'\s'));

  /// The current branch has no upstream yet, so a push publishes it. A detached HEAD has no branch to publish.
  bool get unpublished => currentBranch != null && !detached && !currentBranch!.hasUpstream && _remotes.isNotEmpty;

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  bool _live(int generation) => !_disposed && generation == _generation;

  Future<T?> _quiet<T>(Future<T> future) => future.then<T?>((value) => value, onError: (Object _) => null);

  Future<void> start() async {
    final generation = ++_generation;
    final path = this.path;
    _changesLoading = true;
    _remotesLoading = true;
    _branchesLoading = true;
    _commitsLoading = true;
    _notify();
    Future.sync(() => GitApi.startFsWatcher(path)).catchError((Object _) {});
    _loadAuth(generation);
    final results = await Future.wait<Object?>([
      _quiet(GitApi.changedFiles(path)),
      _quiet(GitApi.listRemotes(path)),
      _quiet(GitApi.listBranches(path)),
      _quiet(GitApi.logEntries(path)),
      _quiet(GitApi.stashList(path)),
      _quiet<GitAheadBehind?>(GitApi.aheadBehind(path)),
      _quiet(GitApi.isMerging(path)),
      _quiet(GitApi.mergeConflictFiles(path)),
    ]);
    if (!_live(generation)) return;
    if (results[0] case final List<GitChangedFile> v) {
      _files = v;
      _filesRevision++;
      _changesError = false;
    } else {
      _changesError = true;
    }
    if (results[1] case final List<GitRemoteInfo> v) _remotes = v;
    if (results[2] case final List<GitBranchInfo> v) _branches = v;
    if (results[3] case final List<GitLogEntry> v) {
      _commits = v;
      _commitsError = false;
    } else {
      _commitsError = true;
    }
    if (results[4] case final List<GitStashEntry> v) _stashes = v;
    if (results[5] case final GitAheadBehind v) _aheadBehind = v;
    if (results[6] case final bool v) _merging = v;
    if (results[7] case final List<String> v) _conflicts = v;
    _changesLoading = false;
    _remotesLoading = false;
    _branchesLoading = false;
    _commitsLoading = false;
    _notify();
    _syncProtection();
    _syncAutoFetch();
  }

  /// Points the controller at [project]. A different path drops all state and reloads; the same path only
  /// takes the new [status].
  void switchProject(Project project, GitStatus? status) {
    final moved = project.path != path;
    final changed = project != _project || status != _gitStatus;
    _project = project;
    _gitStatus = status;
    if (!moved) {
      if (changed) _notify();
      return;
    }
    Future.sync(GitApi.stopFsWatcher).catchError((Object _) {});
    _generation++;
    _autoFetch?.cancel();
    _autoFetch = null;
    _branches = const [];
    _files = const [];
    _commits = const [];
    _commitsError = false;
    _remotes = const [];
    _stashes = const [];
    _aheadBehind = null;
    _merging = false;
    _conflicts = const [];
    _protectionKey = '';
    _branchProtected = false;
    _busy = null;
    _busyToken = null;
    start();
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    _changes?.cancel();
    _autoFetch?.cancel();
    Future.sync(GitApi.stopFsWatcher).catchError((Object _) {});
    super.dispose();
  }

  /// Runs one user operation. Only one runs at a time; a second call fails with `StateError('busy')`.
  Future<T> run<T>(String key, Future<T> Function() action) async {
    if (_busy != null) throw StateError('busy');
    final token = Object();
    _busyToken = token;
    _busy = key;
    _notify();
    try {
      return await action();
    } finally {
      if (identical(_busyToken, token)) {
        _busy = null;
        _busyToken = null;
        _notify();
      }
    }
  }

  void _emitStatus() => AppSignals.emit(refreshGitStatusSignal);

  void _headChanged() {
    onHeadChanged?.call();
    _emitStatus();
  }

  void _onRepoChanged() {
    final generation = _generation;
    final path = this.path;
    _refreshChanges(path, generation);
    _refreshLog(path, generation);
    _refreshAheadBehind(path, generation, emitOnChange: true);
    _refreshMergeState(path, generation);
  }

  Future<void> refreshAll() async {
    final generation = _generation;
    final path = this.path;
    await Future.wait([
      _refreshChanges(path, generation),
      _refreshLog(path, generation),
      _refreshAheadBehind(path, generation),
      _refreshMergeState(path, generation),
      _refreshStashes(path, generation),
      _refreshBranches(path, generation).catchError((Object _) {}),
      _refreshRemotes(path, generation),
      _loadAuth(generation),
    ]);
  }

  Future<void> _refreshRemotes(String path, int generation) async {
    if (!_live(generation)) return;
    try {
      final value = await GitApi.listRemotes(path);
      if (!_live(generation)) return;
      _remotes = value;
      _notify();
      _syncProtection();
      _syncAutoFetch();
    } catch (_) {}
  }

  Future<void> retryChanges() async {
    final generation = _generation;
    _changesLoading = true;
    _notify();
    await _refreshChanges(path, generation);
    if (!_live(generation)) return;
    _changesLoading = false;
    _notify();
  }

  Future<void> _loadAuth(int generation) async {
    try {
      final state = await GitAuthApi.getState();
      if (_disposed) return;
      _auth = state;
      _notify();
      if (_live(generation)) _syncProtection();
    } catch (_) {}
  }

  Future<void> _refreshChanges(String path, int generation) async {
    if (!_live(generation)) return;
    try {
      final value = await GitApi.changedFiles(path);
      if (!_live(generation)) return;
      _files = value;
      _filesRevision++;
      _changesError = false;
    } catch (_) {
      if (!_live(generation)) return;
      _changesError = true;
    }
    _notify();
  }

  Future<void> _refreshLog(String path, int generation) async {
    if (!_live(generation)) return;
    try {
      final value = await GitApi.logEntries(path);
      if (!_live(generation)) return;
      _commits = value;
      _commitsError = false;
      _notify();
    } catch (_) {
      if (!_live(generation)) return;
      _commitsError = true;
      _notify();
    }
  }

  Future<void> retryCommits() async {
    final generation = _generation;
    _commitsLoading = true;
    _notify();
    await _refreshLog(path, generation);
    if (!_live(generation)) return;
    _commitsLoading = false;
    _notify();
  }

  Future<void> _refreshStashes(String path, int generation) async {
    if (!_live(generation)) return;
    try {
      final value = await GitApi.stashList(path);
      if (!_live(generation)) return;
      _stashes = value;
      _notify();
    } catch (_) {}
  }

  /// [emitOnChange] tells the rest of the app (project chips) when the counts moved, for refreshes that do not
  /// already emit the status signal.
  Future<void> _refreshAheadBehind(String path, int generation, {bool emitOnChange = false}) async {
    if (!_live(generation)) return;
    try {
      final value = await GitApi.aheadBehind(path);
      if (!_live(generation)) return;
      final before = _aheadBehind;
      _aheadBehind = value;
      _notify();
      if (emitOnChange && (before?.ahead != value?.ahead || before?.behind != value?.behind)) _emitStatus();
    } catch (_) {}
  }

  Future<void> _refreshMergeState(String path, int generation) async {
    if (!_live(generation)) return;
    try {
      final results = await Future.wait<Object>([GitApi.isMerging(path), GitApi.mergeConflictFiles(path)]);
      if (!_live(generation)) return;
      _merging = results[0] as bool;
      _conflicts = results[1] as List<String>;
      _notify();
    } catch (_) {}
  }

  /// Throws on failure, like the branch operations that await it.
  Future<void> _refreshBranches(String path, int generation) async {
    if (!_live(generation)) return;
    final value = await GitApi.listBranches(path);
    if (!_live(generation)) return;
    _branches = value;
    _notify();
    _syncProtection();
  }

  void _syncProtection() {
    final branch = currentBranch?.name;
    final path = this.path;
    final key = '$path|${branch ?? ''}|${_remotes.isNotEmpty}|${_auth?.github?.username ?? ''}|${_auth?.gitlab?.username ?? ''}';
    if (key == _protectionKey) return;
    _protectionKey = key;
    if (_branchProtected) {
      _branchProtected = false;
      _notify();
    }
    if (branch == null || _remotes.isEmpty) return;
    GitAuthApi.branchProtection(path).then((value) {
      if (_disposed || _protectionKey != key) return;
      _branchProtected = value;
      _notify();
    }, onError: (Object _) {});
  }

  /// Auto-fetch follows the user's setting; it also needs a remote.
  void setAutoFetch(bool enabled) {
    _autoFetchEnabled = enabled;
    _syncAutoFetch();
  }

  void _syncAutoFetch() {
    if (_disposed) return;
    if (!_autoFetchEnabled || _remotes.isEmpty) {
      _autoFetch?.cancel();
      _autoFetch = null;
      return;
    }
    if (_autoFetch != null) return;
    _runAutoFetch();
    _autoFetch = Timer.periodic(gitAutoFetchInterval, (_) => _runAutoFetch());
  }

  Future<void> _runAutoFetch() async {
    if (_busy != null || ghAppHidden() || _remotes.isEmpty) return;
    final generation = _generation;
    final path = this.path;
    try {
      await GitApi.fetch(path);
    } catch (_) {
      return;
    }
    _refreshAheadBehind(path, generation, emitOnChange: true);
  }

  Future<void> _afterHeadChange(String path, int generation, {bool merge = false}) async {
    _headChanged();
    await _refreshChanges(path, generation);
    _refreshLog(path, generation);
    _refreshAheadBehind(path, generation);
    if (merge) _refreshMergeState(path, generation);
  }

  Future<void> _fileOp(String key, Future<void> Function(String path) action) => run(key, () async {
    final generation = _generation;
    final path = this.path;
    await action(path);
    await _refreshChanges(path, generation);
    _emitStatus();
  });

  Future<void> stage(String file) => _fileOp('stage:$file', (path) => GitApi.stageFile(path, file));

  Future<void> unstage(String file) => _fileOp('unstage:$file', (path) => GitApi.unstageFile(path, file));

  Future<void> stageAll() => _fileOp('stage-all', (path) => GitApi.stageFile(path, '.'));

  Future<void> unstageAll() => _fileOp('unstage-all', (path) => GitApi.unstageFile(path, '.'));

  Future<void> discardFile(String file) => _fileOp('discard:$file', (path) => GitApi.discardFile(path, file));

  /// Stashes everything first so the discarded work can still be recovered.
  Future<void> discardAll() => run('discard-all', () async {
    final generation = _generation;
    final path = this.path;
    await GitApi.stashPush(path);
    await GitApi.discardChanges(path, false);
    await _refreshStashes(path, generation);
    await _refreshChanges(path, generation);
    _emitStatus();
    _refreshLog(path, generation);
  });

  Future<void> _stashOp(String key, Future<void> Function(String path) action, {bool refreshChanges = true}) => run(key, () async {
    final generation = _generation;
    final path = this.path;
    await action(path);
    await _refreshStashes(path, generation);
    if (refreshChanges) {
      await _refreshChanges(path, generation);
      _emitStatus();
      _refreshLog(path, generation);
    }
  });

  Future<void> stash() => _stashOp('stash', (path) => GitApi.stashPush(path));

  Future<void> stashApply(int index) => _stashOp('stash:apply:$index', (path) => GitApi.stashApply(path, index));

  Future<void> stashPop(int index) => _stashOp('stash:pop:$index', (path) => GitApi.stashPop(path, index));

  Future<void> stashDrop(int index) => _stashOp('stash:drop:$index', (path) => GitApi.stashDrop(path, index), refreshChanges: false);

  /// Stages everything first when nothing is staged.
  Future<void> commit(String message, {bool amend = false}) => run('commit', () async {
    final generation = _generation;
    final path = this.path;
    final hasStaged = _files.any(isStagedChange);
    if (!hasStaged) await GitApi.stageFile(path, '.');
    await GitApi.commit(path, message, amend);
    _headChanged();
    _refreshChanges(path, generation);
    _refreshLog(path, generation);
    _refreshAheadBehind(path, generation);
  });

  /// Commits on a new [branch], publishes it and opens a pull request against the current branch.
  /// [onCommitted] runs right after the commit lands, before publishing.
  Future<void> commitToPullRequest(String branch, String message, String title, {VoidCallback? onCommitted}) => run('commit-pr', () async {
    final generation = _generation;
    final path = this.path;
    final base = currentBranch?.name;
    if (base == null) throw StateError('no current branch');
    final hasStaged = _files.any(isStagedChange);
    try {
      await GitApi.createBranch(path, branch);
      await GitApi.switchBranch(path, branch);
      if (!hasStaged) await GitApi.stageFile(path, '.');
      await GitApi.commit(path, message, false);
      onCommitted?.call();
      await GitApi.branchPublish(path, branch);
      final url = await GitAuthApi.openPullRequest(path, branch, base, title);
      OpenerApi.openUrl(url).catchError((Object e) => onError?.call(e));
    } finally {
      await _refreshBranches(path, generation).catchError((Object _) {});
      _headChanged();
      _refreshChanges(path, generation);
      _refreshLog(path, generation);
      _refreshAheadBehind(path, generation);
    }
  });

  /// Publishes the branch instead when it has no upstream yet. [force] always pushes.
  Future<void> push({bool force = false}) => run('push', () async {
    final generation = _generation;
    final path = this.path;
    if (force) {
      await GitApi.pushForce(path);
      _emitStatus();
      _refreshAheadBehind(path, generation);
      return;
    }
    final current = currentBranch;
    if (unpublished && current != null) {
      await GitApi.branchPublish(path, current.name);
      await _refreshBranches(path, generation);
    } else {
      await GitApi.push(path);
    }
    await _afterHeadChange(path, generation, merge: true);
  });

  Future<void> pull() => run('pull', () async {
    final generation = _generation;
    final path = this.path;
    await GitApi.pull(path);
    await _afterHeadChange(path, generation, merge: true);
  });

  Future<void> fetch() => run('fetch', () async {
    final generation = _generation;
    final path = this.path;
    await GitApi.fetch(path);
    await _afterHeadChange(path, generation, merge: true);
  });

  Future<void> sync() => run('sync', () async {
    final generation = _generation;
    final path = this.path;
    await GitApi.pull(path);
    await GitApi.push(path);
    await _afterHeadChange(path, generation, merge: true);
  });

  Future<void> switchBranch(String name) async {
    if (_branches.any((b) => b.name == name && b.isCurrent)) return;
    await run('switch:$name', () async {
      final generation = _generation;
      final path = this.path;
      await GitApi.switchBranch(path, name);
      await _refreshBranches(path, generation);
      await _afterHeadChange(path, generation);
    });
  }

  Future<void> createBranch(String name) => run('create-branch', () async {
    final generation = _generation;
    final path = this.path;
    await GitApi.createBranch(path, name);
    await GitApi.switchBranch(path, name);
    await _refreshBranches(path, generation);
    await _afterHeadChange(path, generation);
  });

  Future<void> deleteBranch(String name) => run('delete:$name', () async {
    final generation = _generation;
    final path = this.path;
    await GitApi.deleteBranch(path, name);
    await _refreshBranches(path, generation);
  });

  Future<void> publishBranch(String name) => run('publish:$name', () async {
    final generation = _generation;
    final path = this.path;
    await GitApi.branchPublish(path, name);
    await _refreshBranches(path, generation);
    _refreshAheadBehind(path, generation);
    _refreshLog(path, generation);
  });

  /// [kind] is `ours`, `theirs` or `manual`.
  Future<void> resolve(String kind, String file) => run('resolve:$kind', () async {
    final generation = _generation;
    final path = this.path;
    await switch (kind) {
      'ours' => GitApi.resolveConflictOurs(path, file),
      'theirs' => GitApi.resolveConflictTheirs(path, file),
      _ => GitApi.resolveConflictManual(path, file),
    };
    await _refreshMergeState(path, generation);
    await _refreshChanges(path, generation);
  });

  Future<void> abortMerge() => run('abort-merge', () async {
    final generation = _generation;
    final path = this.path;
    await GitApi.abortMerge(path);
    await _refreshMergeState(path, generation);
    await _refreshChanges(path, generation);
    _refreshLog(path, generation);
    _headChanged();
  });

  Future<void> undoCommit() => run('undo-commit', () async {
    final generation = _generation;
    final path = this.path;
    await GitApi.undoCommit(path);
    await _refreshChanges(path, generation);
    _refreshLog(path, generation);
    _headChanged();
  });

  Future<void> undoPull() => run('undo-pull', () async {
    final generation = _generation;
    final path = this.path;
    await GitApi.undoPull(path);
    await _refreshChanges(path, generation);
    _refreshLog(path, generation);
    _refreshAheadBehind(path, generation);
    _headChanged();
  });

  /// Background reload of the connected accounts; never takes the operation lock and never throws.
  Future<void> refreshAuth() => _loadAuth(_generation);

  Future<void> disconnect(String provider) => run('disconnect', () async {
    await GitAuthApi.disconnect(provider);
    await _loadAuth(_generation);
  });
}
