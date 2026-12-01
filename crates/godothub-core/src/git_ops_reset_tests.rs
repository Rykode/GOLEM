//! Tests for reset, revert, cherry-pick, ignore and identity (included from `git_ops.rs`).

use super::*;
use std::fs;
use std::path::{Path, PathBuf};

fn sh(dir: &Path, args: &[&str]) {
    let base = [
        "-c",
        "user.name=t",
        "-c",
        "user.email=t@t",
        "-c",
        "commit.gpgsign=false",
        "-c",
        "core.autocrlf=false",
    ];
    let all: Vec<&str> = base.iter().copied().chain(args.iter().copied()).collect();
    git_helpers::git_cmd(dir.to_str().unwrap(), all).unwrap();
}

fn out(dir: &Path, args: &[&str]) -> String {
    git_helpers::git_cmd(dir.to_str().unwrap(), args.iter().copied()).unwrap()
}

/// An isolated machine: the global config, the system config and the home folder all live under `root`, so a
/// test can never read or write the developer's real settings.
fn iso(root: &Path) -> Vec<(String, String)> {
    let home = root.join("home");
    fs::create_dir_all(&home).unwrap();
    let s = |p: PathBuf| p.to_string_lossy().to_string();
    vec![
        ("GIT_CONFIG_GLOBAL".into(), s(root.join("global.gitconfig"))),
        ("GIT_CONFIG_NOSYSTEM".into(), "1".into()),
        ("HOME".into(), s(home.clone())),
        ("USERPROFILE".into(), s(home)),
        ("XDG_CONFIG_HOME".into(), s(root.join("xdg"))),
        ("GIT_COMMITTER_NAME".into(), "t".into()),
        ("GIT_COMMITTER_EMAIL".into(), "t@t".into()),
        ("GIT_AUTHOR_NAME".into(), "t".into()),
        ("GIT_AUTHOR_EMAIL".into(), "t@t".into()),
        ("LANGUAGE".into(), "fr".into()),
    ]
}

fn refs(env: &[(String, String)]) -> Vec<(&str, &str)> {
    env.iter().map(|(k, v)| (k.as_str(), v.as_str())).collect()
}

struct Fixture {
    dir: PathBuf,
    env: Vec<(String, String)>,
}

impl Fixture {
    fn new(name: &str) -> Fixture {
        let root = std::env::temp_dir().join(format!("godothub-rpi-{name}-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        let dir = root.join("repo");
        fs::create_dir_all(&dir).unwrap();
        sh(&dir, &["init", "-q"]);
        let env = iso(&root);
        Fixture { dir, env }
    }

    fn p(&self) -> &str {
        self.dir.to_str().unwrap()
    }

    fn commit(&self, file: &str, body: &str) {
        fs::write(self.dir.join(file), body).unwrap();
        sh(&self.dir, &["add", "."]);
        sh(&self.dir, &["commit", "-q", "-m", file]);
    }

    fn read(&self, file: &str) -> String {
        fs::read_to_string(self.dir.join(file)).unwrap()
    }

    fn head(&self) -> String {
        out(&self.dir, &["rev-parse", "HEAD"])
    }

    fn branch(&self) -> String {
        out(&self.dir, &["rev-parse", "--abbrev-ref", "HEAD"])
    }

    fn subject(&self) -> String {
        out(&self.dir, &["log", "-1", "--format=%s"])
    }

    fn state(&self) -> OperationState {
        operation_state(self.p(), &refs(&self.env)).unwrap()
    }

    fn clean(&self) -> bool {
        out(&self.dir, &["status", "--porcelain"]).is_empty()
    }

    /// base (a.txt), then `side` with s.txt and a.txt=side, and the main branch with a.txt=main: picking the last
    /// `side` commit conflicts on a.txt. Returns that commit.
    fn conflicting(&self) -> String {
        self.commit("a.txt", "base\n");
        let main = self.branch();
        sh(&self.dir, &["checkout", "-q", "-b", "side"]);
        self.commit("s.txt", "s\n");
        self.commit("a.txt", "side\n");
        let side = self.head();
        sh(&self.dir, &["checkout", "-q", &main]);
        self.commit("a.txt", "main\n");
        side
    }
}

fn reflog(f: &Fixture) -> Vec<ReflogEntry> {
    read_reflog(f.p(), 10, &refs(&f.env)).unwrap()
}

#[test]
fn hard_reset_is_restorable_via_undo() {
    let f = Fixture::new("hard");
    f.commit("a.txt", "one\n");
    let first = f.head();
    f.commit("a.txt", "two\n");
    let second = f.head();
    fs::write(f.dir.join("a.txt"), "dirty work\n").unwrap();
    let env = refs(&f.env);
    let result = reset_to(f.p(), &first, ResetMode::Hard, &env).unwrap();
    assert_eq!(result.hash, first);
    assert!(
        !result.snapshot_id.is_empty(),
        "a dirty hard reset saves a snapshot"
    );
    assert_eq!(f.read("a.txt"), "one\n");
    let newest = reflog(&f).remove(0);
    assert_eq!(newest.action, ReflogAction::Reset);
    assert!(newest.reversible);
    undo_entry(f.p(), "HEAD@{0}", &first, &env).unwrap();
    assert_eq!(f.head(), second);
    assert_eq!(f.read("a.txt"), "two\n");
    restore_snapshot(f.p(), &result.snapshot_id, &env).unwrap();
    assert_eq!(
        f.read("a.txt"),
        "dirty work\n",
        "the uncommitted work came back byte for byte"
    );
}

#[test]
fn hard_reset_keeps_untracked_files_and_snapshots_only_tracked_ones() {
    let f = Fixture::new("hard-untracked");
    f.commit("a.txt", "one\n");
    let first = f.head();
    f.commit("a.txt", "two\n");
    fs::write(f.dir.join("a.txt"), "dirty\n").unwrap();
    fs::write(f.dir.join("new.txt"), "untracked\n").unwrap();
    let env = refs(&f.env);
    let result = reset_to(f.p(), &first, ResetMode::Hard, &env).unwrap();
    assert_eq!(f.read("new.txt"), "untracked\n");
    let snapshots = list_snapshots(f.p(), &env).unwrap();
    assert_eq!(snapshots.len(), 1);
    assert_eq!(snapshots[0].file_count, 1);
    assert_eq!(snapshots[0].id, result.snapshot_id);
}

#[test]
fn hard_reset_on_a_clean_tree_saves_nothing() {
    let f = Fixture::new("hard-clean");
    f.commit("a.txt", "one\n");
    let first = f.head();
    f.commit("a.txt", "two\n");
    let env = refs(&f.env);
    let result = reset_to(f.p(), &first, ResetMode::Hard, &env).unwrap();
    assert!(result.snapshot_id.is_empty());
    assert!(list_snapshots(f.p(), &env).unwrap().is_empty());
    assert_eq!(f.read("a.txt"), "one\n");
}

#[test]
fn soft_and_mixed_reset_keep_the_work() {
    let f = Fixture::new("soft-mixed");
    f.commit("a.txt", "one\n");
    let first = f.head();
    f.commit("b.txt", "two\n");
    let env = refs(&f.env);
    let soft = reset_to(f.p(), &first, ResetMode::Soft, &env).unwrap();
    assert!(soft.snapshot_id.is_empty());
    assert_eq!(f.head(), first);
    assert_eq!(out(&f.dir, &["status", "--porcelain"]), "A  b.txt");
    reset_to(f.p(), &first, ResetMode::Mixed, &env).unwrap();
    assert_eq!(out(&f.dir, &["status", "--porcelain"]), "?? b.txt");
    assert_eq!(f.read("b.txt"), "two\n");
}

#[test]
fn reset_refuses_bad_targets_no_commits_and_a_half_done_operation() {
    let f = Fixture::new("reset-refuse");
    let env = refs(&f.env);
    assert!(reset_to(f.p(), "HEAD", ResetMode::Hard, &env)
        .unwrap_err()
        .contains("no commits"));
    let side = f.conflicting();
    assert!(reset_to(f.p(), "nope", ResetMode::Soft, &env)
        .unwrap_err()
        .contains("no commit"));
    assert!(reset_to(f.p(), "--hard", ResetMode::Soft, &env).is_err());
    start_sequence(f.p(), Sequence::CherryPick, &[side], &env).unwrap();
    let head = f.head();
    let err = reset_to(f.p(), "HEAD~1", ResetMode::Hard, &env).unwrap_err();
    assert!(err.contains("in progress"), "{err}");
    assert_eq!(f.head(), head);
    assert!(list_snapshots(f.p(), &env).unwrap().is_empty());
    assert!(reset_to("/definitely/not/a/repo", "HEAD", ResetMode::Soft, &env).is_err());
}

#[test]
fn revert_creates_an_inverse_commit_and_undo_takes_it_back() {
    let f = Fixture::new("revert");
    f.commit("a.txt", "one\n");
    f.commit("b.txt", "two\n");
    let before = f.head();
    let env = refs(&f.env);
    let result = start_sequence(f.p(), Sequence::Revert, &[before.clone()], &env).unwrap();
    assert_eq!(result.state, MergeState::Clean);
    assert!(!f.dir.join("b.txt").exists());
    assert!(f.subject().starts_with("Revert"), "{}", f.subject());
    assert_eq!(f.state(), OperationState::Idle);
    let newest = reflog(&f).remove(0);
    assert_eq!(newest.action, ReflogAction::Revert, "{newest:?}");
    assert!(newest.reversible);
    let now = f.head();
    undo_entry(f.p(), "HEAD@{0}", &now, &env).unwrap();
    assert_eq!(f.head(), before);
    assert!(f.dir.join("b.txt").exists());
}

#[test]
fn revert_of_a_merge_commit_uses_the_first_parent() {
    let f = Fixture::new("revert-merge");
    f.commit("base.txt", "base\n");
    let main = f.branch();
    sh(&f.dir, &["checkout", "-q", "-b", "side"]);
    f.commit("side.txt", "side\n");
    sh(&f.dir, &["checkout", "-q", &main]);
    f.commit("main.txt", "main\n");
    sh(
        &f.dir,
        &["merge", "-q", "--no-ff", "-m", "merge side", "side"],
    );
    let merge = f.head();
    let env = refs(&f.env);
    let result = start_sequence(f.p(), Sequence::Revert, &[merge], &env).unwrap();
    assert_eq!(result.state, MergeState::Clean);
    assert!(!f.dir.join("side.txt").exists());
    assert!(f.dir.join("main.txt").exists());
}

#[test]
fn revert_conflict_leaves_reverting_and_abort_restores() {
    let f = Fixture::new("revert-conflict");
    f.commit("a.txt", "one\n");
    f.commit("a.txt", "two\n");
    let target = f.head();
    f.commit("a.txt", "three\n");
    let head = f.head();
    let env = refs(&f.env);
    let result = start_sequence(f.p(), Sequence::Revert, &[target], &env).unwrap();
    assert_eq!(result.state, MergeState::Conflicts);
    assert_eq!(result.conflicts, vec!["a.txt".to_string()]);
    assert_eq!(f.state(), OperationState::Reverting);
    assert!(start_sequence(f.p(), Sequence::Revert, &[head.clone()], &env).is_err());
    abort_operation(f.p(), &env).unwrap();
    assert_eq!(f.state(), OperationState::Idle);
    assert_eq!(f.head(), head);
    assert!(f.clean());
    assert_eq!(f.read("a.txt"), "three\n");
}

#[test]
fn cherry_pick_applies_a_commit_and_undo_drops_it() {
    let f = Fixture::new("pick");
    f.commit("base.txt", "base\n");
    let main = f.branch();
    sh(&f.dir, &["checkout", "-q", "-b", "side"]);
    f.commit("side.txt", "side\n");
    let side = f.head();
    sh(&f.dir, &["checkout", "-q", &main]);
    f.commit("main.txt", "main\n");
    let before = f.head();
    let env = refs(&f.env);
    let result = start_sequence(f.p(), Sequence::CherryPick, &[side], &env).unwrap();
    assert_eq!(result.state, MergeState::Clean);
    assert_eq!(f.read("side.txt"), "side\n");
    let newest = reflog(&f).remove(0);
    assert_eq!(newest.action, ReflogAction::CherryPick, "{newest:?}");
    assert!(newest.reversible);
    let now = f.head();
    undo_entry(f.p(), "HEAD@{0}", &now, &env).unwrap();
    assert_eq!(f.head(), before);
    assert!(!f.dir.join("side.txt").exists());
}

#[test]
fn cherry_pick_conflict_leaves_cherry_picking_state_and_abort_restores() {
    let f = Fixture::new("pick-conflict");
    let side = f.conflicting();
    let head = f.head();
    let env = refs(&f.env);
    let result = start_sequence(f.p(), Sequence::CherryPick, &[side.clone()], &env).unwrap();
    assert_eq!(result.state, MergeState::Conflicts);
    assert_eq!(result.conflicts, vec!["a.txt".to_string()]);
    assert_eq!(f.state(), OperationState::CherryPicking);
    let err = start_sequence(f.p(), Sequence::CherryPick, &[side], &env).unwrap_err();
    assert!(err.contains("in progress"), "{err}");
    let again = continue_operation(f.p(), &env).unwrap();
    assert_eq!(
        again.state,
        MergeState::Conflicts,
        "continuing with unresolved files stays put"
    );
    abort_operation(f.p(), &env).unwrap();
    assert_eq!(f.state(), OperationState::Idle);
    assert_eq!(f.head(), head);
    assert!(f.clean());
    assert_eq!(f.read("a.txt"), "main\n");
}

#[test]
fn cherry_pick_continue_finishes_after_the_conflict_is_resolved() {
    let f = Fixture::new("pick-continue");
    let side = f.conflicting();
    let env = refs(&f.env);
    start_sequence(f.p(), Sequence::CherryPick, &[side], &env).unwrap();
    fs::write(f.dir.join("a.txt"), "resolved\n").unwrap();
    sh(&f.dir, &["add", "a.txt"]);
    let result = continue_operation(f.p(), &env).unwrap();
    assert_eq!(result.state, MergeState::Clean);
    assert_eq!(f.state(), OperationState::Idle);
    assert_eq!(f.subject(), "a.txt");
    assert_eq!(f.read("a.txt"), "resolved\n");
    let newest = reflog(&f).remove(0);
    assert_eq!(newest.action, ReflogAction::CherryPick, "{newest:?}");
}

#[test]
fn cherry_pick_of_a_commit_already_here_does_nothing() {
    let f = Fixture::new("pick-applied");
    f.commit("a.txt", "one\n");
    let first = f.head();
    f.commit("b.txt", "two\n");
    let head = f.head();
    let env = refs(&f.env);
    let result = start_sequence(f.p(), Sequence::CherryPick, &[first], &env).unwrap();
    assert_eq!(result.state, MergeState::UpToDate);
    assert_eq!(f.head(), head);
    assert_eq!(f.state(), OperationState::Idle);
}

#[test]
fn cherry_pick_that_becomes_empty_is_skipped_not_left_half_done() {
    let f = Fixture::new("pick-empty");
    f.commit("base.txt", "base\n");
    let main = f.branch();
    sh(&f.dir, &["checkout", "-q", "-b", "side"]);
    f.commit("x.txt", "same\n");
    let side = f.head();
    sh(&f.dir, &["checkout", "-q", &main]);
    f.commit("x.txt", "same\n");
    let head = f.head();
    let env = refs(&f.env);
    let result = start_sequence(f.p(), Sequence::CherryPick, &[side], &env).unwrap();
    assert_eq!(result.state, MergeState::UpToDate);
    assert_eq!(f.state(), OperationState::Idle);
    assert_eq!(f.head(), head);
    assert!(f.clean());
}

#[test]
fn cherry_pick_refuses_when_local_changes_are_in_the_way_and_changes_nothing() {
    let f = Fixture::new("pick-dirty");
    let side = f.conflicting();
    fs::write(f.dir.join("a.txt"), "my local edit\n").unwrap();
    let env = refs(&f.env);
    let err = start_sequence(f.p(), Sequence::CherryPick, &[side], &env).unwrap_err();
    assert!(!err.is_empty());
    assert_eq!(f.state(), OperationState::Idle);
    assert_eq!(f.read("a.txt"), "my local edit\n");
}

#[test]
fn cherry_pick_and_revert_validate_input() {
    let f = Fixture::new("pick-input");
    let env = refs(&f.env);
    assert!(start_sequence(f.p(), Sequence::CherryPick, &["x".into()], &env).is_err());
    f.commit("a.txt", "one\n");
    assert!(start_sequence(f.p(), Sequence::CherryPick, &[], &env).is_err());
    assert!(start_sequence(f.p(), Sequence::Revert, &["-x".into()], &env).is_err());
    assert!(start_sequence(f.p(), Sequence::Revert, &["nope".into()], &env).is_err());
    assert!(continue_operation(f.p(), &env).is_err());
    assert!(abort_operation(f.p(), &env).is_err());
}

#[test]
fn picked_or_reverted_commits_on_a_remote_are_not_undoable() {
    let f = Fixture::new("pick-remote");
    f.commit("a.txt", "one\n");
    f.commit("b.txt", "two\n");
    let env = refs(&f.env);
    start_sequence(f.p(), Sequence::Revert, &[f.head()], &env).unwrap();
    sh(&f.dir, &["update-ref", "refs/remotes/origin/main", "HEAD"]);
    let newest = reflog(&f).remove(0);
    assert_eq!(newest.action, ReflogAction::Revert);
    assert!(!newest.reversible, "a pushed revert must not be rewritten");
    let now = f.head();
    assert!(undo_entry(f.p(), "HEAD@{0}", &now, &env).is_err());
}

#[test]
fn operations_do_not_depend_on_the_language() {
    let f = Fixture::new("pick-lang");
    let side = f.conflicting();
    let mut owned = f.env.clone();
    owned.push(("LANG".into(), "fr_FR.UTF-8".into()));
    let env = refs(&owned);
    let result = start_sequence(f.p(), Sequence::CherryPick, &[side], &env).unwrap();
    assert_eq!(result.state, MergeState::Conflicts);
    assert_eq!(
        operation_state(f.p(), &env).unwrap(),
        OperationState::CherryPicking
    );
}

#[test]
fn ignore_appends_once_and_never_duplicates() {
    let f = Fixture::new("ignore");
    f.commit("a.txt", "one\n");
    let env = refs(&f.env);
    let first = ignore_add(f.p(), "*.tmp", IgnoreScope::Repo, &env).unwrap();
    assert!(first.added);
    let again = ignore_add(f.p(), "*.tmp", IgnoreScope::Repo, &env).unwrap();
    assert!(!again.added);
    ignore_add(f.p(), "/build/", IgnoreScope::Repo, &env).unwrap();
    assert_eq!(f.read(".gitignore"), "*.tmp\n/build/\n");
    assert!(
        !ignore_add(f.p(), "  *.tmp  ", IgnoreScope::Repo, &env)
            .unwrap()
            .added
    );
    fs::write(f.dir.join("x.tmp"), "x").unwrap();
    assert_eq!(out(&f.dir, &["status", "--porcelain"]), "?? .gitignore");
}

#[test]
fn ignore_keeps_the_files_line_endings_and_adds_a_missing_final_newline() {
    let f = Fixture::new("ignore-eol");
    let env = refs(&f.env);
    fs::write(f.dir.join(".gitignore"), "one\r\ntwo").unwrap();
    ignore_add(f.p(), "three", IgnoreScope::Repo, &env).unwrap();
    assert_eq!(f.read(".gitignore"), "one\r\ntwo\r\nthree\r\n");
    assert!(
        !ignore_add(f.p(), "two", IgnoreScope::Repo, &env)
            .unwrap()
            .added
    );
}

#[test]
fn ignore_normalises_patterns_and_rejects_nonsense() {
    assert_eq!(
        normalize_ignore_pattern("  ./build\\out/  ").unwrap(),
        "build/out/"
    );
    assert_eq!(normalize_ignore_pattern("a//b").unwrap(), "a/b");
    assert_eq!(normalize_ignore_pattern("\\#notes").unwrap(), "\\#notes");
    assert_eq!(
        normalize_ignore_pattern("dir\\file name").unwrap(),
        "dir/file name"
    );
    assert_eq!(normalize_ignore_pattern("my\\ file").unwrap(), "my\\ file");
    for bad in ["", "   ", "/", "#comment", "a\nb", "!"] {
        assert!(normalize_ignore_pattern(bad).is_err(), "{bad:?}");
    }
}

#[test]
fn global_ignore_uses_the_configured_file_or_the_default_and_never_the_real_one() {
    let f = Fixture::new("ignore-global");
    f.commit("a.txt", "one\n");
    let env = refs(&f.env);
    let default = ignore_add(f.p(), "*.log", IgnoreScope::Global, &env).unwrap();
    let xdg = f
        .env
        .iter()
        .find(|(k, _)| k == "XDG_CONFIG_HOME")
        .unwrap()
        .1
        .clone();
    assert!(
        Path::new(&default.file).starts_with(&xdg),
        "{}",
        default.file
    );
    assert_eq!(fs::read_to_string(&default.file).unwrap(), "*.log\n");
    assert!(
        !ignore_add(f.p(), "*.log", IgnoreScope::Global, &env)
            .unwrap()
            .added
    );
    let custom = f.dir.parent().unwrap().join("my-excludes");
    git_helpers::git_cmd(
        f.p(),
        [
            "config",
            "--file",
            &f.env[0].1,
            "core.excludesFile",
            custom.to_str().unwrap(),
        ],
    )
    .unwrap();
    let result = ignore_add(f.p(), "*.bak", IgnoreScope::Global, &env).unwrap();
    assert_eq!(Path::new(&result.file), custom);
    assert_eq!(fs::read_to_string(&custom).unwrap(), "*.bak\n");
    assert!(
        !f.dir.join(".gitignore").exists(),
        "global scope never touches the project"
    );
}

#[test]
fn identity_set_is_local_to_the_repo_unless_scope_is_global() {
    let f = Fixture::new("identity");
    f.commit("a.txt", "one\n");
    let env = refs(&f.env);
    let none = identity_get(f.p(), IdentityScope::Effective, &env).unwrap();
    assert!(
        none.name.is_empty() && none.email.is_empty(),
        "an isolated machine has no identity"
    );
    identity_set(
        f.p(),
        IdentityScope::Repo,
        "Repo Person",
        "repo@example.com",
        &env,
    )
    .unwrap();
    let local = identity_get(f.p(), IdentityScope::Repo, &env).unwrap();
    assert_eq!(
        (local.name.as_str(), local.email.as_str()),
        ("Repo Person", "repo@example.com")
    );
    let global = identity_get(f.p(), IdentityScope::Global, &env).unwrap();
    assert!(
        global.name.is_empty(),
        "a repo setting must not leak into the global config"
    );
    identity_set(
        f.p(),
        IdentityScope::Global,
        "Global Person",
        "global@example.com",
        &env,
    )
    .unwrap();
    let global = identity_get(f.p(), IdentityScope::Global, &env).unwrap();
    assert_eq!(global.email, "global@example.com");
    assert!(
        fs::read_to_string(&f.env[0].1)
            .unwrap()
            .contains("Global Person"),
        "the isolated global file was the one written"
    );
    assert_eq!(
        identity_get(f.p(), IdentityScope::Repo, &env).unwrap().name,
        "Repo Person"
    );
    let effective = identity_get(f.p(), IdentityScope::Effective, &env).unwrap();
    assert_eq!(
        effective.name, "Repo Person",
        "the repository's setting wins"
    );
}

#[test]
fn identity_set_validates_and_refuses_the_read_only_scope() {
    let f = Fixture::new("identity-bad");
    let env = refs(&f.env);
    for (name, email) in [
        ("", "a@b.c"),
        ("A", ""),
        ("A", "nope"),
        ("A", "a b@c.d"),
        ("<A>", "a@b.c"),
        ("A", "@b.c"),
    ] {
        assert!(
            identity_set(f.p(), IdentityScope::Repo, name, email, &env).is_err(),
            "{name:?} {email:?}"
        );
    }
    assert!(identity_set(f.p(), IdentityScope::Effective, "A", "a@b.c", &env).is_err());
    assert!(identity_get("/definitely/not/a/repo", IdentityScope::Repo, &env).is_err());
}

fn status_in(f: &Fixture, env: &[(&str, &str)]) -> String {
    let out = git_env(f.p(), &["status", "--porcelain"], env).unwrap();
    git_helpers::output_stdout(&out).trim().to_string()
}

#[test]
fn git_itself_honours_the_global_ignore_file_we_wrote() {
    let f = Fixture::new("ignore-global-effect");
    f.commit("a.txt", "one\n");
    let env = refs(&f.env);
    fs::write(f.dir.join("x.log"), "x").unwrap();
    assert_eq!(status_in(&f, &env), "?? x.log");
    ignore_add(f.p(), "*.log", IgnoreScope::Global, &env).unwrap();
    assert_eq!(
        status_in(&f, &env),
        "",
        "git reads the default global ignore file"
    );
}

#[test]
fn global_ignore_falls_back_to_the_home_folder_when_xdg_is_empty() {
    let f = Fixture::new("ignore-global-home");
    f.commit("a.txt", "one\n");
    let mut owned = f.env.clone();
    owned.retain(|(k, _)| k != "XDG_CONFIG_HOME");
    owned.push(("XDG_CONFIG_HOME".into(), String::new()));
    let env = refs(&owned);
    let home = owned.iter().find(|(k, _)| k == "HOME").unwrap().1.clone();
    fs::write(f.dir.join("y.log"), "y").unwrap();
    let result = ignore_add(f.p(), "*.log", IgnoreScope::Global, &env).unwrap();
    assert_eq!(
        Path::new(&result.file),
        Path::new(&home).join(".config").join("git").join("ignore")
    );
    assert_eq!(status_in(&f, &env), "");
}

#[test]
fn a_revert_with_nothing_to_undo_is_skipped_not_left_half_done() {
    let f = Fixture::new("revert-empty");
    f.commit("x.txt", "0\n");
    f.commit("x.txt", "1\n");
    let changed = f.head();
    f.commit("x.txt", "0\n");
    let head = f.head();
    let env = refs(&f.env);
    let result = start_sequence(f.p(), Sequence::Revert, &[changed], &env).unwrap();
    assert_eq!(result.state, MergeState::UpToDate);
    assert_eq!(f.state(), OperationState::Idle);
    assert_eq!(f.head(), head);
    assert!(f.clean());
}
