final _backslashes = RegExp(r'\\');
final _trailingSlashes = RegExp(r'/+$');
final _caseInsensitiveRoot = RegExp(r'^(?:[a-z]:|//)', caseSensitive: false);

String _slashed(String path) => path.replaceAll(_backslashes, '/').replaceAll(_trailingSlashes, '');

String normalizeWorktreePath(String path) {
  final normalized = _slashed(path);
  return _caseInsensitiveRoot.hasMatch(normalized) ? normalized.toLowerCase() : normalized;
}

bool isWithinWorktree(String projectPath, String worktreePath) {
  final project = normalizeWorktreePath(projectPath);
  final root = normalizeWorktreePath(worktreePath);
  return project == root || project.startsWith('$root/');
}

String worktreeProjectPath(String projectPath, String currentRoot, String nextRoot) {
  final project = _slashed(projectPath);
  final root = _slashed(currentRoot);
  final tail = root.length >= project.length ? '' : project.substring(root.length);
  final joined = '${_slashed(nextRoot)}$tail';
  return projectPath.contains(r'\') ? joined.replaceAll('/', r'\') : joined;
}

/// The last folder name of [path], whatever the separators.
String worktreeFolderName(String path) {
  final slashed = _slashed(path);
  return slashed.substring(slashed.lastIndexOf('/') + 1);
}

/// Where a worktree for the existing branch [branch] goes by default: a sibling of the repository, named like the branch.
/// git only checks out an existing branch when the folder has the branch's name, so the name is the branch itself.
String branchWorktreePath(String repositoryPath, String branch) {
  final path = _slashed(repositoryPath);
  final joined = '${path.substring(0, path.lastIndexOf('/') + 1)}$branch';
  return repositoryPath.contains(r'\') ? joined.replaceAll('/', r'\') : joined;
}

final _unusableFolderChars = RegExp(r'[\\/:*?"<>|\s\x00-\x1f]');
final _reservedFolderNames = RegExp(r'^(?:con|prn|aux|nul|com[1-9]|lpt[1-9])(?:\.|$)', caseSensitive: false);

/// A branch name that can be a worktree folder name as it is, on every system: a slash would become two folders, and
/// Windows refuses some characters, reserved device names and a trailing dot (git allows all of them in branch names).
bool branchFitsWorktreeFolder(String branch) =>
    branch.isNotEmpty && !branch.contains(_unusableFolderChars) && !_reservedFolderNames.hasMatch(branch) && !branch.endsWith('.');

String defaultWorktreePath(String projectPath) {
  final path = _slashed(projectPath);
  final split = path.lastIndexOf('/');
  final joined = '${path.substring(0, split + 1)}${path.substring(split + 1)}-worktree';
  // Show it in the same style as the project path, so a Windows path stays with backslashes.
  return projectPath.contains(r'\') ? joined.replaceAll('/', r'\') : joined;
}
