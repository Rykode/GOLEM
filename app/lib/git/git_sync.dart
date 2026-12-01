enum GitSyncAction { none, publish, push, pull, sync, fetch }

/// The primary Sync button: publish an unpublished branch, otherwise always pull then push, like VS Code's Sync Changes.
/// [ahead] and [behind] are shown on the button; push, pull and fetch alone stay in the Sync menu.
GitSyncAction syncActionFor({required bool hasRemote, required bool branchPublished, required int ahead, required int behind}) {
  if (!hasRemote) return GitSyncAction.none;
  if (!branchPublished) return GitSyncAction.publish;
  return GitSyncAction.sync;
}
