//! Fix round 1 tests for the merge, reset, cherry-pick, ignore and identity work (included from `git_ops.rs`).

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

/// An isolated machine: global config, system config and home folder all live under `root`.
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
        let root =
            std::env::temp_dir().join(format!("godothub-fix1-{name}-{}", std::process::id()));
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

    fn state(&self) -> OperationState {
        operation_state(self.p(), &refs(&self.env)).unwrap()
    }

    /// The last `side` commit conflicts with the main branch on a.txt. Returns that commit.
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

fn failing_hook(f: &Fixture, name: &str) {
    let hooks = f.dir.join(".git").join("hooks");
    fs::create_dir_all(&hooks).unwrap();
    let file = hooks.join(name);
    fs::write(&file, "#!/bin/sh\necho hook-said-no >&2\nexit 1\n").unwrap();
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        fs::set_permissions(&file, fs::Permissions::from_mode(0o755)).unwrap();
    }
}

#[test]
fn continue_with_a_failing_commit_hook_keeps_the_resolved_work() {
    let f = Fixture::new("continue-hook");
    let side = f.conflicting();
    let env = refs(&f.env);
    start_sequence(f.p(), Sequence::CherryPick, &[side], &env).unwrap();
    fs::write(f.dir.join("a.txt"), "resolved\n").unwrap();
    sh(&f.dir, &["add", "a.txt"]);
    let head = f.head();
    failing_hook(&f, "pre-commit");
    let err = continue_operation(f.p(), &env).unwrap_err();
    assert!(err.contains("hook-said-no"), "{err}");
    assert_eq!(f.state(), OperationState::CherryPicking, "left as it was");
    assert_eq!(f.head(), head);
    assert_eq!(f.read("a.txt"), "resolved\n");
    assert_eq!(
        out(&f.dir, &["show", ":a.txt"]),
        "resolved",
        "the resolved index is intact"
    );
    // Once the hook is gone the same continue finishes.
    fs::remove_file(f.dir.join(".git").join("hooks").join("pre-commit")).unwrap();
    let done = continue_operation(f.p(), &env).unwrap();
    assert_eq!(done.state, MergeState::Clean);
    assert_eq!(f.read("a.txt"), "resolved\n");
}

#[test]
fn continue_that_resolves_to_what_head_has_is_a_real_empty_pick() {
    let f = Fixture::new("continue-empty");
    let side = f.conflicting();
    let env = refs(&f.env);
    let head = f.head();
    start_sequence(f.p(), Sequence::CherryPick, &[side], &env).unwrap();
    fs::write(f.dir.join("a.txt"), "main\n").unwrap();
    sh(&f.dir, &["add", "a.txt"]);
    let result = continue_operation(f.p(), &env).unwrap();
    assert_eq!(result.state, MergeState::UpToDate);
    assert_eq!(f.state(), OperationState::Idle);
    assert_eq!(f.head(), head);
}

#[test]
fn hard_reset_saves_untracked_and_ignored_files_the_target_would_overwrite() {
    let f = Fixture::new("hard-collide");
    f.commit("a.txt", "one\n");
    f.commit("b.txt", "target b\n");
    f.commit("c.txt", "target c\n");
    let target = f.head();
    sh(&f.dir, &["rm", "-q", "b.txt"]);
    sh(&f.dir, &["rm", "-q", "--cached", "c.txt"]);
    fs::write(f.dir.join(".gitignore"), "c.txt\n").unwrap();
    sh(&f.dir, &["add", ".gitignore"]);
    sh(&f.dir, &["commit", "-q", "-m", "drop b and c"]);
    fs::write(f.dir.join("b.txt"), "my untracked b\n").unwrap();
    fs::write(f.dir.join("c.txt"), "my ignored c\n").unwrap();
    fs::write(f.dir.join("other.txt"), "unrelated untracked\n").unwrap();
    let env = refs(&f.env);
    let result = reset_to(f.p(), &target, ResetMode::Hard, &env).unwrap();
    assert!(
        !result.snapshot_id.is_empty(),
        "colliding files alone are enough to snapshot"
    );
    assert_eq!(f.read("b.txt"), "target b\n");
    assert_eq!(f.read("c.txt"), "target c\n");
    assert_eq!(f.read("other.txt"), "unrelated untracked\n");
    let snapshots = list_snapshots(f.p(), &env).unwrap();
    assert_eq!(snapshots.len(), 1);
    assert_eq!(
        snapshots[0].file_count, 2,
        "b and c, not the unrelated file"
    );
    restore_snapshot(f.p(), &result.snapshot_id, &env).unwrap();
    assert_eq!(f.read("b.txt"), "my untracked b\n");
    assert_eq!(f.read("c.txt"), "my ignored c\n");
}

#[test]
fn reset_target_ancestry_is_reported() {
    let f = Fixture::new("ancestor");
    f.commit("a.txt", "one\n");
    let first = f.head();
    let main = f.branch();
    sh(&f.dir, &["checkout", "-q", "-b", "side"]);
    f.commit("s.txt", "s\n");
    let side = f.head();
    sh(&f.dir, &["checkout", "-q", &main]);
    f.commit("m.txt", "m\n");
    let env = refs(&f.env);
    assert!(target_is_ancestor(f.p(), &first, &env).unwrap());
    assert!(target_is_ancestor(f.p(), "HEAD", &env).unwrap());
    assert!(!target_is_ancestor(f.p(), &side, &env).unwrap());
    assert!(target_is_ancestor(f.p(), "nope", &env).is_err());
}

#[test]
fn a_merge_that_stops_without_conflicts_is_not_reported_as_conflicts() {
    let f = Fixture::new("merge-stopped");
    f.commit("a.txt", "base\n");
    let main = f.branch();
    sh(&f.dir, &["checkout", "-q", "-b", "side"]);
    f.commit("s.txt", "s\n");
    sh(&f.dir, &["checkout", "-q", &main]);
    f.commit("m.txt", "m\n");
    failing_hook(&f, "pre-merge-commit");
    let env = refs(&f.env);
    let result = merge_branch(f.p(), "side", MergeStrategy::NoFf, &env).unwrap();
    assert_eq!(result.state, MergeState::Stopped);
    assert!(result.conflicts.is_empty());
    assert_eq!(f.state(), OperationState::Merging);
}

#[test]
fn remote_urls_accept_existing_paths_with_spaces_and_refuse_option_like_hosts() {
    let f = Fixture::new("url-spaces");
    let spaced = f.dir.parent().unwrap().join("my remote");
    fs::create_dir_all(&spaced).unwrap();
    assert!(valid_remote_url(spaced.to_str().unwrap()).is_ok());
    assert!(valid_remote_url("/no/such folder/repo.git").is_err());
    for bad in [
        "ssh://-oProxyCommand=x/repo",
        "ssh://git@-oProxyCommand=x/repo",
        "git+ssh://-host/repo",
        "git@-host:owner/repo.git",
        "-host:owner/repo.git",
    ] {
        assert!(valid_remote_url(bad).is_err(), "{bad}");
    }
    for good in [
        "ssh://git@github.com/o/r.git",
        "git@github.com:o/r.git",
        "https://user:token@example.com/o/r.git",
    ] {
        assert!(valid_remote_url(good).is_ok(), "{good}");
    }
}

#[test]
fn credentials_are_scrubbed_from_urls_and_git_messages() {
    assert_eq!(
        scrub_credentials("https://user:secret@example.com/o/r.git"),
        "https://example.com/o/r.git"
    );
    assert_eq!(
        scrub_credentials("https://TOKEN@example.com/o/r.git"),
        "https://example.com/o/r.git"
    );
    assert_eq!(
        scrub_credentials("ssh://git@github.com/o/r.git"),
        "ssh://git@github.com/o/r.git"
    );
    assert_eq!(
        scrub_credentials(
            "fatal: unable to access 'https://u:p@h.com/r.git/': denied; also http://a:b@x.org"
        ),
        "fatal: unable to access 'https://h.com/r.git/': denied; also http://x.org"
    );
    assert_eq!(scrub_credentials("no urls here"), "no urls here");
    let f = Fixture::new("scrub-details");
    f.commit("a.txt", "x\n");
    sh(
        &f.dir,
        &[
            "remote",
            "add",
            "origin",
            "https://user:secret@example.com/o/r.git",
        ],
    );
    let details = remote_details(f.p(), &refs(&f.env)).unwrap();
    assert_eq!(details[0].url, "https://example.com/o/r.git");
}

#[test]
fn ignore_keeps_an_escaped_trailing_space_and_accepts_negation() {
    assert_eq!(normalize_ignore_pattern("name\\ ").unwrap(), "name\\ ");
    assert_eq!(
        trim_ignore_end("name\\\\ "),
        "name\\\\",
        "an even number of backslashes does not escape the space"
    );
    assert_eq!(normalize_ignore_pattern("  name   ").unwrap(), "name");
    assert_eq!(normalize_ignore_pattern("!keep.txt").unwrap(), "!keep.txt");
    assert_eq!(
        normalize_ignore_pattern("\\!literal").unwrap(),
        "\\!literal"
    );
    assert!(normalize_ignore_pattern("!").is_err());
    let f = Fixture::new("ignore-escaped");
    let env = refs(&f.env);
    assert!(
        ignore_add(f.p(), "a\\ ", IgnoreScope::Repo, &env)
            .unwrap()
            .added
    );
    assert!(
        !ignore_add(f.p(), "a\\ ", IgnoreScope::Repo, &env)
            .unwrap()
            .added
    );
    assert_eq!(f.read(".gitignore"), "a\\ \n");
    assert!(
        ignore_add(f.p(), "!keep.txt", IgnoreScope::Repo, &env)
            .unwrap()
            .added
    );
    assert_eq!(f.read(".gitignore"), "a\\ \n!keep.txt\n");
}

#[test]
fn global_ignore_follows_core_excludes_file_from_any_scope_and_expands_tilde() {
    let f = Fixture::new("ignore-scopes");
    f.commit("a.txt", "one\n");
    let env = refs(&f.env);
    let local = f.dir.parent().unwrap().join("local-excludes");
    sh(
        &f.dir,
        &[
            "config",
            "--local",
            "core.excludesFile",
            local.to_str().unwrap(),
        ],
    );
    let result = ignore_add(f.p(), "*.one", IgnoreScope::Global, &env).unwrap();
    assert_eq!(Path::new(&result.file), local);
    sh(
        &f.dir,
        &["config", "--local", "--unset", "core.excludesFile"],
    );
    git_helpers::git_cmd(
        f.p(),
        [
            "config",
            "--file",
            &f.env[0].1,
            "core.excludesFile",
            "~/tilde-excludes",
        ],
    )
    .unwrap();
    let home = f.env.iter().find(|(k, _)| k == "HOME").unwrap().1.clone();
    let result = ignore_add(f.p(), "*.two", IgnoreScope::Global, &env).unwrap();
    assert_eq!(
        Path::new(&result.file),
        Path::new(&home).join("tilde-excludes")
    );
    assert_eq!(fs::read_to_string(&result.file).unwrap(), "*.two\n");
}

#[test]
fn identity_values_that_start_with_a_dash_are_stored_as_values() {
    let f = Fixture::new("identity-dash");
    let env = refs(&f.env);
    identity_set(
        f.p(),
        IdentityScope::Repo,
        "-Dash Name",
        "-d@example.com",
        &env,
    )
    .unwrap();
    let got = identity_get(f.p(), IdentityScope::Repo, &env).unwrap();
    assert_eq!(got.name, "-Dash Name");
    assert_eq!(got.email, "-d@example.com");
}
