#[allow(unused_imports)]
use std::collections::HashMap;
#[allow(unused_imports)]
use super::types::*;
use super::error::CoreError;
use crate::host::app;

pub async fn clone_repo(url: String, dest: String) -> Result<String, CoreError> {
    let app = app()?;
    godothub_core::git_auth::ensure_gitlab_fresh(&app).await;
    godothub_core::git::clone_repo(app, url, dest).await.map_err(CoreError::from)
}

pub async fn get_git_status(path: String) -> Result<GitStatus, CoreError> {
    Ok(godothub_core::git::get_git_status(path).await)
}

pub async fn batch_git_status(paths: Vec<String>) -> Result<HashMap<String, GitStatus>, CoreError> {
    Ok(godothub_core::git::batch_git_status(paths).await)
}

pub async fn open_terminal(path: String) -> Result<(), CoreError> {
    let app = app()?;
    godothub_core::git::open_terminal(app, path).await.map_err(CoreError::from)
}

pub async fn git_pull(path: String) -> Result<String, CoreError> {
    godothub_core::git_auth::ensure_gitlab_fresh(&app()?).await;
    godothub_core::git::git_pull(path).await.map_err(CoreError::from)
}

pub async fn git_fetch(path: String) -> Result<String, CoreError> {
    godothub_core::git_auth::ensure_gitlab_fresh(&app()?).await;
    godothub_core::git::git_fetch(path).await.map_err(CoreError::from)
}

pub async fn git_push(path: String, force: Option<bool>) -> Result<String, CoreError> {
    godothub_core::git_auth::ensure_gitlab_fresh(&app()?).await;
    godothub_core::git::git_push(path, force).await.map_err(CoreError::from)
}

pub async fn git_log_entries(path: String) -> Result<Vec<GitLogEntry>, CoreError> {
    godothub_core::git::git_log_entries(path).await.map_err(CoreError::from)
}

pub async fn git_commit_times(path: String, hashes: Vec<String>) -> Result<Vec<CommitTime>, CoreError> {
    godothub_core::git::git_commit_times(path, hashes).await.map_err(CoreError::from)
}

pub async fn git_list_remotes(path: String) -> Result<Vec<GitRemoteInfo>, CoreError> {
    godothub_core::git::git_list_remotes(path).await.map_err(CoreError::from)
}

pub async fn git_ahead_behind(path: String) -> Result<Option<GitAheadBehind>, CoreError> {
    godothub_core::git::git_ahead_behind(path).await.map_err(CoreError::from)
}

pub async fn git_show_commit(path: String, hash: String) -> Result<GitCommitDetails, CoreError> {
    godothub_core::git::git_show_commit(path, hash).await.map_err(CoreError::from)
}

pub async fn git_list_branches(path: String) -> Result<Vec<GitBranchInfo>, CoreError> {
    godothub_core::git::git_list_branches(path).await.map_err(CoreError::from)
}

pub async fn git_branch_publish(path: String, name: String) -> Result<(), CoreError> {
    godothub_core::git_auth::ensure_gitlab_fresh(&app()?).await;
    godothub_core::git::git_branch_publish(path, name).await.map_err(CoreError::from)
}

pub async fn git_switch_branch(path: String, name: String) -> Result<(), CoreError> {
    godothub_core::git::git_switch_branch(path, name).await.map_err(CoreError::from)
}

pub async fn git_create_branch(path: String, name: String) -> Result<(), CoreError> {
    godothub_core::git::git_create_branch(path, name).await.map_err(CoreError::from)
}

pub async fn git_delete_branch(path: String, name: String) -> Result<(), CoreError> {
    godothub_core::git::git_delete_branch(path, name).await.map_err(CoreError::from)
}

pub async fn git_stash_push(path: String, paths: Option<Vec<String>>) -> Result<String, CoreError> {
    godothub_core::git::git_stash_push(path, paths).await.map_err(CoreError::from)
}

pub async fn git_stash_list(path: String) -> Result<Vec<GitStashEntry>, CoreError> {
    godothub_core::git::git_stash_list(path).await.map_err(CoreError::from)
}

pub async fn git_stash_apply(path: String, index: usize) -> Result<(), CoreError> {
    godothub_core::git::git_stash_apply(path, index).await.map_err(CoreError::from)
}

pub async fn git_stash_show(path: String, index: usize) -> Result<GitDiffResult, CoreError> {
    godothub_core::git::git_stash_show(path, index).await.map_err(CoreError::from)
}

pub async fn git_stash_pop(path: String, index: usize) -> Result<(), CoreError> {
    godothub_core::git::git_stash_pop(path, index).await.map_err(CoreError::from)
}

pub async fn git_stash_drop(path: String, index: usize) -> Result<(), CoreError> {
    godothub_core::git::git_stash_drop(path, index).await.map_err(CoreError::from)
}

pub async fn git_changed_files(path: String) -> Result<Vec<GitChangedFile>, CoreError> {
    godothub_core::git::git_changed_files(path).await.map_err(CoreError::from)
}

pub async fn git_discard_changes(path: String, remove_untracked: bool) -> Result<(), CoreError> {
    godothub_core::git::git_discard_changes(path, remove_untracked).await.map_err(CoreError::from)
}

pub async fn git_discard_file(path: String, file_path: String) -> Result<(), CoreError> {
    godothub_core::git::git_discard_file(path, file_path).await.map_err(CoreError::from)
}

pub async fn git_init_project(path: String, options: Option<GitInitOptions>) -> Result<GitInitOutcome, CoreError> {
    godothub_core::git::git_init_project(path, options).await.map_err(CoreError::from)
}

pub async fn git_is_available() -> Result<bool, CoreError> {
    Ok(godothub_core::git::git_is_available().await)
}

pub async fn git_stage_file(path: String, file_path: String) -> Result<(), CoreError> {
    godothub_core::git::git_stage_file(path, file_path).await.map_err(CoreError::from)
}

pub async fn git_unstage_file(path: String, file_path: String) -> Result<(), CoreError> {
    godothub_core::git::git_unstage_file(path, file_path).await.map_err(CoreError::from)
}

pub async fn git_commit(path: String, message: String, amend: bool) -> Result<String, CoreError> {
    godothub_core::git::git_commit(path, message, amend).await.map_err(CoreError::from)
}

pub async fn git_file_diff(path: String, file_path: String) -> Result<GitDiffResult, CoreError> {
    godothub_core::git::git_file_diff(path, file_path).await.map_err(CoreError::from)
}

pub async fn git_undo_commit(path: String) -> Result<(), CoreError> {
    godothub_core::git::git_undo_commit(path).await.map_err(CoreError::from)
}

pub async fn git_undo_pull(path: String) -> Result<(), CoreError> {
    godothub_core::git::git_undo_pull(path).await.map_err(CoreError::from)
}

pub async fn git_merge_conflict_files(path: String) -> Result<Vec<String>, CoreError> {
    godothub_core::git::git_merge_conflict_files(path).await.map_err(CoreError::from)
}

pub async fn git_resolve_conflict_ours(path: String, file_path: String) -> Result<(), CoreError> {
    godothub_core::git::git_resolve_conflict_ours(path, file_path).await.map_err(CoreError::from)
}

pub async fn git_resolve_conflict_theirs(path: String, file_path: String) -> Result<(), CoreError> {
    godothub_core::git::git_resolve_conflict_theirs(path, file_path).await.map_err(CoreError::from)
}

pub async fn git_resolve_conflict_manual(path: String, file_path: String) -> Result<(), CoreError> {
    godothub_core::git::git_resolve_conflict_manual(path, file_path).await.map_err(CoreError::from)
}

pub async fn git_abort_merge(path: String) -> Result<(), CoreError> {
    godothub_core::git::git_abort_merge(path).await.map_err(CoreError::from)
}

pub async fn git_is_merging(path: String) -> Result<bool, CoreError> {
    godothub_core::git::git_is_merging(path).await.map_err(CoreError::from)
}

pub async fn git_worktree_list(path: String) -> Result<Vec<GitWorktree>, CoreError> {
    godothub_core::git::git_worktree_list(path).await.map_err(CoreError::from)
}

pub async fn git_worktree_switch(path: String, worktree_path: String) -> Result<(), CoreError> {
    godothub_core::git::git_worktree_switch(path, worktree_path).await.map_err(CoreError::from)
}

pub async fn git_worktree_add(path: String, worktree_path: String, branch: Option<String>) -> Result<(), CoreError> {
    godothub_core::git::git_worktree_add(path, worktree_path, branch).await.map_err(CoreError::from)
}

pub async fn git_worktree_remove(path: String, worktree_path: String, force: Option<bool>) -> Result<(), CoreError> {
    godothub_core::git::git_worktree_remove(path, worktree_path, force).await.map_err(CoreError::from)
}

pub async fn git_reflog(path: String, limit: u32) -> Result<Vec<ReflogEntry>, CoreError> {
    godothub_core::git_ops::git_reflog(path, limit).await.map_err(CoreError::from)
}

pub async fn git_undo(path: String, entry_id: String, expected_hash: String) -> Result<UndoResult, CoreError> {
    godothub_core::git_ops::git_undo(path, entry_id, expected_hash).await.map_err(CoreError::from)
}

pub async fn git_discard_safe(path: String, files: Vec<String>) -> Result<SafeDiscardResult, CoreError> {
    godothub_core::git_ops::git_discard_safe(path, files).await.map_err(CoreError::from)
}

pub async fn git_restore_snapshot(path: String, id: String) -> Result<Vec<String>, CoreError> {
    godothub_core::git_ops::git_restore_snapshot(path, id).await.map_err(CoreError::from)
}

pub async fn git_discard_snapshots(path: String) -> Result<Vec<DiscardSnapshot>, CoreError> {
    godothub_core::git_ops::git_discard_snapshots(path).await.map_err(CoreError::from)
}

pub async fn git_merge(path: String, branch: String, strategy: MergeStrategy) -> Result<MergeResult, CoreError> {
    godothub_core::git_ops::git_merge(path, branch, strategy).await.map_err(CoreError::from)
}

pub async fn git_list_tags(path: String) -> Result<Vec<TagInfo>, CoreError> {
    godothub_core::git_ops::git_list_tags(path).await.map_err(CoreError::from)
}

pub async fn git_create_tag(path: String, name: String, target: String, message: Option<String>) -> Result<(), CoreError> {
    godothub_core::git_ops::git_create_tag(path, name, target, message).await.map_err(CoreError::from)
}

pub async fn git_delete_tag(path: String, name: String) -> Result<(), CoreError> {
    godothub_core::git_ops::git_delete_tag(path, name).await.map_err(CoreError::from)
}

pub async fn git_push_tag(path: String, remote: String, name: String) -> Result<(), CoreError> {
    godothub_core::git_auth::ensure_gitlab_fresh(&app()?).await;
    godothub_core::git_ops::git_push_tag(path, remote, name).await.map_err(CoreError::from)
}

pub async fn git_delete_remote_tag(path: String, remote: String, name: String) -> Result<(), CoreError> {
    godothub_core::git_auth::ensure_gitlab_fresh(&app()?).await;
    godothub_core::git_ops::git_delete_remote_tag(path, remote, name).await.map_err(CoreError::from)
}

pub async fn git_remote_details(path: String) -> Result<Vec<RemoteDetail>, CoreError> {
    godothub_core::git_ops::git_remote_details(path).await.map_err(CoreError::from)
}

pub async fn git_remote_add(path: String, name: String, url: String) -> Result<(), CoreError> {
    godothub_core::git_ops::git_remote_add(path, name, url).await.map_err(CoreError::from)
}

pub async fn git_remote_remove(path: String, name: String) -> Result<(), CoreError> {
    godothub_core::git_ops::git_remote_remove(path, name).await.map_err(CoreError::from)
}

pub async fn git_remote_rename(path: String, old: String, new: String) -> Result<(), CoreError> {
    godothub_core::git_ops::git_remote_rename(path, old, new).await.map_err(CoreError::from)
}

pub async fn git_remote_set_url(path: String, name: String, url: String) -> Result<(), CoreError> {
    godothub_core::git_ops::git_remote_set_url(path, name, url).await.map_err(CoreError::from)
}

pub async fn git_file_diff_side(path: String, file_path: String, staged: bool) -> Result<GitDiffResult, CoreError> {
    godothub_core::git_ops::git_file_diff_side(path, file_path, staged).await.map_err(CoreError::from)
}

pub async fn git_stage_patch(path: String, patch: String, reverse: bool) -> Result<(), CoreError> {
    godothub_core::git_ops::git_stage_patch(path, patch, reverse).await.map_err(CoreError::from)
}

pub async fn git_reset(path: String, target: String, mode: ResetMode) -> Result<ResetResult, CoreError> {
    godothub_core::git_ops::git_reset(path, target, mode).await.map_err(CoreError::from)
}

pub async fn git_reset_target_is_ancestor(path: String, target: String) -> Result<bool, CoreError> {
    godothub_core::git_ops::git_reset_target_is_ancestor(path, target).await.map_err(CoreError::from)
}

pub async fn git_revert(path: String, hash: String) -> Result<MergeResult, CoreError> {
    godothub_core::git_ops::git_revert(path, hash).await.map_err(CoreError::from)
}

pub async fn git_cherry_pick(path: String, hashes: Vec<String>) -> Result<MergeResult, CoreError> {
    godothub_core::git_ops::git_cherry_pick(path, hashes).await.map_err(CoreError::from)
}

pub async fn git_operation_state(path: String) -> Result<OperationState, CoreError> {
    godothub_core::git_ops::git_operation_state(path).await.map_err(CoreError::from)
}

pub async fn git_operation_continue(path: String) -> Result<MergeResult, CoreError> {
    godothub_core::git_ops::git_operation_continue(path).await.map_err(CoreError::from)
}

pub async fn git_operation_abort(path: String) -> Result<(), CoreError> {
    godothub_core::git_ops::git_operation_abort(path).await.map_err(CoreError::from)
}

pub async fn git_ignore_add(path: String, pattern: String, scope: IgnoreScope) -> Result<IgnoreResult, CoreError> {
    godothub_core::git_ops::git_ignore_add(path, pattern, scope).await.map_err(CoreError::from)
}

pub async fn git_identity_get(path: String, scope: IdentityScope) -> Result<GitIdentity, CoreError> {
    godothub_core::git_ops::git_identity_get(path, scope).await.map_err(CoreError::from)
}

pub async fn git_identity_set(path: String, scope: IdentityScope, name: String, email: String) -> Result<(), CoreError> {
    godothub_core::git_ops::git_identity_set(path, scope, name, email).await.map_err(CoreError::from)
}

/// Scene diff of a `.tscn`/`.tres` between two revisions (commit-ish, `:0` for the index, `WORKTREE` for disk, empty
/// for "absent"). Problems come back as `fallback_reason`, never as an error.
pub async fn git_scene_diff(path: String, file: String, rev_a: String, rev_b: String) -> SceneDiff {
    godothub_core::scene_diff::git_scene_diff(path, file, rev_a, rev_b).await
}

/// One version of a file for the asset preview: a commit-ish, `:0` (index), `WORKTREE` (disk) or empty for "absent".
/// Files above 25 MB come back without bytes, and a Git LFS pointer is reported instead of shown.
pub async fn git_blob_at(path: String, file: String, rev: String) -> Result<BlobInfo, CoreError> {
    godothub_core::git_blob::git_blob_at(path, file, rev).await.map_err(CoreError::from)
}

/// Staged files of at least `threshold` bytes (Git LFS pointers are small, so tracked files never show up).
pub async fn git_large_staged(path: String, threshold: u64) -> Result<Vec<LargeStagedFile>, CoreError> {
    godothub_core::git_blob::git_large_staged(path, threshold).await.map_err(CoreError::from)
}

/// Changed files of at least `threshold` bytes that a commit of everything would add (for when nothing is staged and Commit
/// stages it all). Files Git LFS filters are left out.
pub async fn git_large_pending(path: String, threshold: u64) -> Result<Vec<LargeStagedFile>, CoreError> {
    godothub_core::git_blob::git_large_pending(path, threshold).await.map_err(CoreError::from)
}

/// Three-way merge preview of a conflicted `.tscn`/`.tres` (base, ours and theirs come from the index stages).
/// A file that cannot be merged by node comes back with `fallback_reason`, never as an error.
pub async fn git_scene_merge_preview(path: String, file: String) -> SceneMerge {
    godothub_core::scene_merge::git_scene_merge_preview(path, file).await
}

/// Writes the merged file for the given resolutions (backing up the conflict-marker file first) and stages it.
pub async fn git_scene_merge_apply(path: String, file: String, resolutions: Vec<Resolution>) -> Result<(), CoreError> {
    godothub_core::scene_merge::git_scene_merge_apply(path, file, resolutions).await.map_err(CoreError::from)
}

/// Tags HEAD (`godothub/pre-<to>-<yyyymmdd-hhmm>`) and saves uncommitted changes before a Godot version change. A project
/// that is not a git repository comes back with `skipped` set, never as an error.
pub async fn git_snapshot_for_upgrade(path: String, from: String, to: String) -> Result<SnapshotInfo, CoreError> {
    godothub_core::version_snapshot::git_snapshot_for_upgrade(path, from, to).await.map_err(CoreError::from)
}

/// The version snapshots of the project, newest first.
pub async fn git_list_upgrade_snapshots(path: String) -> Result<Vec<SnapshotInfo>, CoreError> {
    godothub_core::version_snapshot::git_list_upgrade_snapshots(path).await.map_err(CoreError::from)
}

/// Puts the project back to a version snapshot (`SnapshotInfo.id`). What is in the tree now is saved first.
pub async fn git_rollback_upgrade(path: String, snapshot_id: String) -> Result<RollbackResult, CoreError> {
    godothub_core::version_snapshot::git_rollback_upgrade(path, snapshot_id).await.map_err(CoreError::from)
}

/// Runs the pre-commit check command in the project folder (0 seconds means the 60 second default). The command is only
/// ever the argument. A command that cannot run comes back as a result with `error` set.
pub async fn run_precommit(path: String, command: String, timeout_secs: u32) -> Result<PrecommitResult, CoreError> {
    godothub_core::precommit::run_precommit(path, command, timeout_secs).await.map_err(CoreError::from)
}

/// Who last changed each line of `file` as of `rev` (empty or `WORKTREE` blames the working tree).
pub async fn git_blame(path: String, file: String, rev: String) -> Result<Vec<BlameRange>, CoreError> {
    godothub_core::git_blame_rebase::git_blame(path, file, rev).await.map_err(CoreError::from)
}

/// Rebases the current branch onto `onto`. Refused with uncommitted tracked changes unless `autostash`. A conflict leaves
/// the repository `Rebasing` (see `git_operation_state`).
pub async fn git_rebase(path: String, onto: String, autostash: bool) -> Result<MergeResult, CoreError> {
    godothub_core::git_blame_rebase::git_rebase(path, onto, autostash).await.map_err(CoreError::from)
}

pub async fn git_rebase_continue(path: String) -> Result<MergeResult, CoreError> {
    godothub_core::git_blame_rebase::git_rebase_continue(path).await.map_err(CoreError::from)
}

pub async fn git_rebase_skip(path: String) -> Result<MergeResult, CoreError> {
    godothub_core::git_blame_rebase::git_rebase_skip(path).await.map_err(CoreError::from)
}

pub async fn git_rebase_abort(path: String) -> Result<(), CoreError> {
    godothub_core::git_blame_rebase::git_rebase_abort(path).await.map_err(CoreError::from)
}

/// The step a rebase in progress is on, or none.
pub async fn git_rebase_progress(path: String) -> Result<Option<RebaseProgress>, CoreError> {
    godothub_core::git_blame_rebase::git_rebase_progress(path).await.map_err(CoreError::from)
}

/// HEAD, branch, remote branch and tag labels for the commit graph.
pub async fn git_log_refs(path: String) -> Result<Vec<RefLabel>, CoreError> {
    godothub_core::git_blame_rebase::git_log_refs(path).await.map_err(CoreError::from)
}
