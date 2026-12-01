import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../api/git.dart';
import '../api/projects.dart';
import '../design/design.dart';
import '../logic/launch_errors.dart';
import '../logic/worktree_paths.dart';
import '../src/rust/api/types.dart';
import '../state/projects.dart' show copyProject;
import '../ui/core/tooltip.dart';
import 'git_actions.dart';

/// A branch that is checked out in a worktree other than the one open in the sidebar.
class BranchWorktree {
  const BranchWorktree({required this.worktree, required this.missing});

  final GitWorktree worktree;

  /// The worktree's folder is gone from disk (git would list it as prunable).
  final bool missing;

  String get path => worktree.path;
  bool get isMain => worktree.isMain;
}

/// Whether a worktree folder exists. Tests replace it, because their worktree paths are not on disk.
Future<bool> Function(String path) worktreeFolderExists = (path) => Directory(path).exists();

/// git refused to switch to or delete a branch that another worktree has checked out; the message says why and what to do.
class WorktreeRefusal implements Exception {
  const WorktreeRefusal(this.message);

  final String message;

  @override
  String toString() => message;
}

enum WorktreeRefusedAction { switchTo, delete }

String _refusalText(WorktreeRefusedAction action, String branch, String? path) {
  final where = path ?? gitTr('worktree_unknown_folder');
  return switch (action) {
    WorktreeRefusedAction.switchTo => gitTr('switch_refused_worktree', args: {'branch': branch, 'path': where}),
    WorktreeRefusedAction.delete => gitTr('delete_refused_worktree', args: {'branch': branch, 'path': where}),
  };
}

WorktreeRefusal worktreeRefusal(WorktreeRefusedAction action, String branch, String? path) =>
    WorktreeRefusal(_refusalText(action, branch, path));

// git says `'b' is already checked out at 'p'` (older) or `'b' is already used by worktree at 'p'`, and the same for delete.
// These are git's English messages; a localized git is not matched (the core does not force a locale on switch or delete),
// which is why the controller first asks for a fresh worktree list and only then reads this text.
final _refusedByGit = RegExp(r"(?:checked out at|used by worktree at) '([^']*)'", caseSensitive: false);

/// The refusal for a git error that says the branch is checked out in another worktree, or null for any other error.
/// The last fallback, for a worktree the fresh list did not show either; normally the controller refuses before calling git.
WorktreeRefusal? worktreeRefusalFromGitError(Object error, WorktreeRefusedAction action, String branch) {
  final match = _refusedByGit.firstMatch('$error');
  return match == null ? null : worktreeRefusal(action, branch, match.group(1));
}

/// The project folder inside [worktree] that matches the open project: a Godot project may sit in a subfolder of the repository.
String worktreeProjectFolder(Project project, String currentRoot, GitWorktree worktree) =>
    worktreeProjectPath(project.path, currentRoot, worktree.path);

/// Opens the worktree in the Godot editor. The library holds one project per repository and launches it by the folder it
/// currently points at, which is the worktree the sidebar is switched to. So this switches the project to [worktree] first,
/// exactly as the Worktrees section's Switch does, then launches it: the Godot version is the project's own. A worktree
/// cannot be imported as a second project (the library refuses another worktree of a project it already holds).
Future<void> openWorktreeInGodot(
  Project project,
  String currentRoot,
  GitWorktree worktree,
  Future<void> Function(Project project) switchTo,
) async {
  final folder = worktreeProjectFolder(project, currentRoot, worktree);
  await GitApi.worktreeSwitch(project.path, folder);
  await switchTo(copyProject(project, path: folder));
  try {
    await ProjectsApi.open(project.id, true);
  } catch (e) {
    reportLaunchError(e);
  }
}

/// The icon that marks a branch checked out in another worktree. The path is in the tooltip.
class GitWorktreeBadge extends StatelessWidget {
  const GitWorktreeBadge({super.key, required this.entry});

  final BranchWorktree entry;

  @override
  Widget build(BuildContext context) {
    final theme = GhTheme.of(context);
    final message = gitTr(
      entry.missing
          ? 'branch_worktree_missing'
          : entry.isMain
          ? 'branch_in_main_worktree'
          : 'branch_in_worktree',
      args: {'path': entry.path},
    );
    final color = entry.missing ? theme.amber : theme.accentBright;
    return GhTooltip(
      message: message,
      child: Semantics(
        label: message,
        child: ExcludeSemantics(
          child: Container(
            padding: EdgeInsets.symmetric(horizontal: theme.space(1), vertical: theme.space(0.5)),
            decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(theme.radiusMd)),
            child: GhIcon(GhIcons.clone, size: theme.space(2.5), color: color),
          ),
        ),
      ),
    );
  }
}
