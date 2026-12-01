//! Partial staging tests: `git_stage_patch` and `file_diff_side` (included from `git_ops.rs`).

use super::*;
use crate::git::GitDiffResult;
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

/// The bytes of a path in the index.
fn staged_bytes(dir: &Path, spec: &str) -> Vec<u8> {
    let o = git_helpers::git_raw(dir.to_str().unwrap(), ["show", spec]).unwrap();
    assert!(o.status.success(), "git show {spec} failed");
    o.stdout
}

struct Repo {
    root: PathBuf,
    dir: PathBuf,
}

impl Repo {
    fn new(name: &str) -> Repo {
        let root =
            std::env::temp_dir().join(format!("godothub-patch-{name}-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        let dir = root.join("repo");
        fs::create_dir_all(&dir).unwrap();
        sh(&dir, &["init", "-q"]);
        Repo { root, dir }
    }

    fn p(&self) -> &str {
        self.dir.to_str().unwrap()
    }

    fn commit(&self, file: &str, body: &[u8]) {
        let target = self.dir.join(file);
        fs::create_dir_all(target.parent().unwrap()).unwrap();
        fs::write(target, body).unwrap();
        sh(&self.dir, &["add", "."]);
        sh(&self.dir, &["commit", "-q", "-m", file]);
    }
}

impl Drop for Repo {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.root);
    }
}

fn numbered(n: u32) -> String {
    (1..=n).map(|i| format!("line {i}\n")).collect()
}

/// A patch from whole hunks of `diff` that `keep` accepts, with the header git wants.
fn hunk_patch(file: &str, diff: &GitDiffResult, keep: impl Fn(usize) -> bool) -> String {
    let mut text = format!("diff --git a/{file} b/{file}\n--- a/{file}\n+++ b/{file}\n");
    for (i, h) in diff.hunks.iter().enumerate() {
        if !keep(i) {
            continue;
        }
        text.push_str(&format!(
            "@@ -{},{} +{},{} @@\n",
            h.old_start, h.old_lines, h.new_start, h.new_lines
        ));
        for l in &h.lines {
            let sign = match l.kind.as_str() {
                "add" => "+",
                "delete" => "-",
                "context" => " ",
                _ => "",
            };
            text.push_str(&format!("{sign}{}\n", l.content));
        }
    }
    text
}

#[test]
fn staging_one_hunk_leaves_the_other_unstaged() {
    let r = Repo::new("hunk");
    r.commit("f.txt", numbered(30).as_bytes());
    let edited = numbered(30)
        .replace("line 3\n", "THREE\n")
        .replace("line 27\n", "TWENTY-SEVEN\n");
    fs::write(r.dir.join("f.txt"), &edited).unwrap();

    let diff = file_diff_side(r.p(), "f.txt", false, &[]).unwrap();
    assert_eq!(diff.hunks.len(), 2, "two separate hunks");
    stage_patch(r.p(), &hunk_patch("f.txt", &diff, |i| i == 0), false, &[]).unwrap();

    let index = String::from_utf8(staged_bytes(&r.dir, ":f.txt")).unwrap();
    assert!(
        index.contains("THREE\n") && index.contains("line 27\n"),
        "first hunk only"
    );
    assert!(!index.contains("TWENTY-SEVEN"));
    assert_eq!(out(&r.dir, &["status", "--porcelain"]), "MM f.txt");
    let still = file_diff_side(r.p(), "f.txt", false, &[]).unwrap();
    assert_eq!(still.hunks.len(), 1, "the other hunk is still unstaged");
    let staged = file_diff_side(r.p(), "f.txt", true, &[]).unwrap();
    assert_eq!(staged.hunks.len(), 1);
    assert_eq!(
        fs::read_to_string(r.dir.join("f.txt")).unwrap(),
        edited,
        "working tree untouched"
    );
}

#[test]
fn the_diff_never_falls_back_to_the_other_side() {
    let r = Repo::new("side");
    r.commit("f.txt", numbered(5).as_bytes());
    fs::write(
        r.dir.join("f.txt"),
        numbered(5).replace("line 2\n", "two\n"),
    )
    .unwrap();
    sh(&r.dir, &["add", "f.txt"]);
    assert!(file_diff_side(r.p(), "f.txt", false, &[])
        .unwrap()
        .hunks
        .is_empty());
    assert_eq!(
        file_diff_side(r.p(), "f.txt", true, &[])
            .unwrap()
            .hunks
            .len(),
        1
    );
}

#[test]
fn staging_selected_lines_produces_a_valid_patch() {
    let r = Repo::new("lines");
    r.commit("f.txt", b"a\nb\nc\nd\ne\n");
    // Two replaced lines in one hunk; only the first pair is selected.
    fs::write(r.dir.join("f.txt"), b"a\nB\nc\nD\ne\n").unwrap();
    // Unselected '-d' stays context, unselected '+D' is dropped. The counts are deliberately wrong: --recount.
    let patch = "diff --git a/f.txt b/f.txt\n--- a/f.txt\n+++ b/f.txt\n@@ -1,99 +1,99 @@\n a\n-b\n+B\n c\n d\n e\n";
    stage_patch(r.p(), patch, false, &[]).unwrap();
    assert_eq!(staged_bytes(&r.dir, ":f.txt"), b"a\nB\nc\nd\ne\n");
    assert_eq!(fs::read(r.dir.join("f.txt")).unwrap(), b"a\nB\nc\nD\ne\n");
    // What is left unstaged is exactly the other change.
    let left = file_diff_side(r.p(), "f.txt", false, &[]).unwrap();
    assert_eq!(left.hunks.len(), 1);
    let kinds: Vec<(&str, &str)> = left.hunks[0]
        .lines
        .iter()
        .filter(|l| l.kind != "context")
        .map(|l| (l.kind.as_str(), l.content.as_str()))
        .collect();
    assert_eq!(kinds, vec![("delete", "d"), ("add", "D")]);
}

#[test]
fn unstaging_reverses_a_hunk_out_of_the_index() {
    let r = Repo::new("reverse");
    r.commit("f.txt", numbered(30).as_bytes());
    let edited = numbered(30)
        .replace("line 3\n", "THREE\n")
        .replace("line 27\n", "TWENTY-SEVEN\n");
    fs::write(r.dir.join("f.txt"), &edited).unwrap();
    sh(&r.dir, &["add", "f.txt"]);

    let staged = file_diff_side(r.p(), "f.txt", true, &[]).unwrap();
    assert_eq!(staged.hunks.len(), 2);
    stage_patch(r.p(), &hunk_patch("f.txt", &staged, |i| i == 1), true, &[]).unwrap();

    let index = String::from_utf8(staged_bytes(&r.dir, ":f.txt")).unwrap();
    assert!(
        index.contains("THREE\n") && index.contains("line 27\n") && !index.contains("TWENTY-SEVEN")
    );
    assert_eq!(
        fs::read_to_string(r.dir.join("f.txt")).unwrap(),
        edited,
        "working tree untouched"
    );
}

#[test]
fn a_file_with_crlf_line_endings_stages_without_corrupting_endings() {
    let r = Repo::new("crlf");
    let original: String = (1..=30).map(|i| format!("line {i}\r\n")).collect();
    r.commit("f.txt", original.as_bytes());
    let edited = original
        .replace("line 3\r\n", "THREE\r\n")
        .replace("line 27\r\n", "TWENTY-SEVEN\r\n");
    fs::write(r.dir.join("f.txt"), &edited).unwrap();

    let diff = file_diff_side(r.p(), "f.txt", false, &[]).unwrap();
    assert!(
        diff.hunks[0]
            .lines
            .iter()
            .all(|l| l.kind == "no_newline" || l.content.ends_with('\r')),
        "the exact diff keeps the carriage returns"
    );
    // The patch is written back with the carriage return each line carries.
    stage_patch(r.p(), &hunk_patch("f.txt", &diff, |i| i == 0), false, &[]).unwrap();

    let expected = original.replace("line 3\r\n", "THREE\r\n");
    assert_eq!(staged_bytes(&r.dir, ":f.txt"), expected.as_bytes());
    assert!(!String::from_utf8(staged_bytes(&r.dir, ":f.txt"))
        .unwrap()
        .replace("\r\n", "")
        .contains('\n'));
}

#[test]
fn no_newline_at_end_of_file_is_preserved() {
    let r = Repo::new("nonl");
    r.commit("f.txt", b"one\ntwo\nthree");
    fs::write(r.dir.join("f.txt"), b"one\ntwo\nTHREE").unwrap();

    let diff = file_diff_side(r.p(), "f.txt", false, &[]).unwrap();
    let marker = diff.hunks[0]
        .lines
        .iter()
        .filter(|l| l.kind == "no_newline")
        .count();
    assert_eq!(
        marker, 2,
        "one marker after the removed line and one after the added line"
    );
    let mut patch = String::from("diff --git a/f.txt b/f.txt\n--- a/f.txt\n+++ b/f.txt\n");
    let h = &diff.hunks[0];
    patch.push_str(&format!(
        "@@ -{},{} +{},{} @@\n",
        h.old_start, h.old_lines, h.new_start, h.new_lines
    ));
    for l in &h.lines {
        let sign = match l.kind.as_str() {
            "add" => "+",
            "delete" => "-",
            "context" => " ",
            _ => "",
        };
        patch.push_str(&format!("{sign}{}\n", l.content));
    }
    stage_patch(r.p(), &patch, false, &[]).unwrap();
    assert_eq!(staged_bytes(&r.dir, ":f.txt"), b"one\ntwo\nTHREE");
    assert_eq!(out(&r.dir, &["status", "--porcelain"]), "M  f.txt");
}

#[test]
fn a_patch_that_no_longer_applies_changes_nothing_and_says_so() {
    let r = Repo::new("stale");
    r.commit("f.txt", numbered(10).as_bytes());
    fs::write(
        r.dir.join("f.txt"),
        numbered(10).replace("line 5\n", "five\n"),
    )
    .unwrap();
    let diff = file_diff_side(r.p(), "f.txt", false, &[]).unwrap();
    let patch = hunk_patch("f.txt", &diff, |_| true);
    // Someone stages a different change to the same line first.
    fs::write(
        r.dir.join("f.txt"),
        numbered(10).replace("line 5\n", "FIVE\n"),
    )
    .unwrap();
    sh(&r.dir, &["add", "f.txt"]);
    let err = stage_patch(r.p(), &patch, false, &[]).unwrap_err();
    assert!(err.contains("may have changed"), "{err}");
    assert_eq!(
        staged_bytes(&r.dir, ":f.txt"),
        numbered(10).replace("line 5\n", "FIVE\n").as_bytes()
    );
}

#[test]
fn bad_input_is_refused() {
    let r = Repo::new("bad");
    r.commit("f.txt", b"a\n");
    assert!(stage_patch(r.p(), "", false, &[]).is_err());
    assert!(stage_patch(r.p(), "not a patch\n", false, &[]).is_err());
    let not_a_repo =
        std::env::temp_dir().join(format!("godothub-patch-norepo-{}", std::process::id()));
    fs::create_dir_all(&not_a_repo).unwrap();
    assert!(stage_patch(
        not_a_repo.to_str().unwrap(),
        "@@ -1 +1 @@\n-a\n+b\n",
        false,
        &[]
    )
    .is_err());
    let _ = fs::remove_dir_all(not_a_repo);
}

#[test]
fn a_project_in_a_subfolder_stages_with_project_relative_paths() {
    let r = Repo::new("sub");
    r.commit("proj/f.txt", numbered(30).as_bytes());
    fs::write(
        r.dir.join("proj/f.txt"),
        numbered(30)
            .replace("line 3\n", "THREE\n")
            .replace("line 27\n", "TWENTY-SEVEN\n"),
    )
    .unwrap();
    let project = r.dir.join("proj");
    let diff = file_diff_side(project.to_str().unwrap(), "f.txt", false, &[]).unwrap();
    assert_eq!(diff.hunks.len(), 2);
    stage_patch(
        project.to_str().unwrap(),
        &hunk_patch("f.txt", &diff, |i| i == 1),
        false,
        &[],
    )
    .unwrap();
    let index = String::from_utf8(staged_bytes(&r.dir, ":proj/f.txt")).unwrap();
    assert!(index.contains("TWENTY-SEVEN") && !index.contains("THREE"));
}

#[test]
fn staging_is_language_independent() {
    let r = Repo::new("lang");
    r.commit("f.txt", numbered(10).as_bytes());
    fs::write(
        r.dir.join("f.txt"),
        numbered(10).replace("line 5\n", "five\n"),
    )
    .unwrap();
    let diff = file_diff_side(
        r.p(),
        "f.txt",
        false,
        &[("LANGUAGE", "fr"), ("LANG", "fr_FR.UTF-8")],
    )
    .unwrap();
    stage_patch(
        r.p(),
        &hunk_patch("f.txt", &diff, |_| true),
        false,
        &[("LANGUAGE", "fr"), ("LANG", "fr_FR.UTF-8")],
    )
    .unwrap();
    assert_eq!(out(&r.dir, &["status", "--porcelain"]), "M  f.txt");
}

#[test]
fn unstaging_selected_lines_keeps_the_other_staged_lines() {
    let r = Repo::new("reverse-lines");
    r.commit("f.txt", b"a\nb\nc\nd\ne\n");
    fs::write(r.dir.join("f.txt"), b"a\nB\nc\nD\ne\n").unwrap();
    sh(&r.dir, &["add", "f.txt"]);
    // The patch the UI builds when only the first pair is selected: the unselected '+D' is context.
    let patch = "diff --git a/f.txt b/f.txt\n--- a/f.txt\n+++ b/f.txt\n@@ -1,5 +1,5 @@\n a\n-b\n+B\n c\n D\n e\n";
    stage_patch(r.p(), patch, true, &[]).unwrap();
    assert_eq!(staged_bytes(&r.dir, ":f.txt"), b"a\nb\nc\nD\ne\n");
    assert_eq!(fs::read(r.dir.join("f.txt")).unwrap(), b"a\nB\nc\nD\ne\n");
}

// --- `\ No newline at end of file` next to a partial selection --------------------------------------------------
//
// The old file ends without a newline (`b`), the new one adds `c`. Git writes `-b`, the marker, `+b`, `+c`. Selecting
// only `+c` would turn `-b` into context that still carries the marker, with a line after it. The UI therefore selects
// the whole block; these patches are what it produces, replayed here with real git.

const NO_NEWLINE_HEAD: &[u8] = b"a\nb";
const NO_NEWLINE_WORK: &[u8] = b"a\nb\nc\n";
const NO_NEWLINE_PATCH: &str = "diff --git a/f.txt b/f.txt\n--- a/f.txt\n+++ b/f.txt\n@@ -1,2 +1,3 @@\n a\n-b\n\\ No newline at end of file\n+b\n+c\n";

fn no_newline_repo(name: &str) -> Repo {
    let r = Repo::new(name);
    r.commit("f.txt", NO_NEWLINE_HEAD);
    fs::write(r.dir.join("f.txt"), NO_NEWLINE_WORK).unwrap();
    r
}

#[test]
fn staging_a_line_after_a_no_newline_line_takes_the_whole_block() {
    let r = no_newline_repo("nonl-block");
    stage_patch(r.p(), NO_NEWLINE_PATCH, false, &[]).unwrap();
    assert_eq!(staged_bytes(&r.dir, ":f.txt"), NO_NEWLINE_WORK);
    assert_eq!(out(&r.dir, &["status", "--porcelain"]), "M  f.txt");
    assert_eq!(fs::read(r.dir.join("f.txt")).unwrap(), NO_NEWLINE_WORK);
}

#[test]
fn the_pair_alone_adds_the_missing_newline_and_leaves_the_new_line_unstaged() {
    let r = no_newline_repo("nonl-pair");
    // `-b`, marker, `+b` selected; `+c` dropped.
    let patch = "diff --git a/f.txt b/f.txt\n--- a/f.txt\n+++ b/f.txt\n@@ -1,2 +1,2 @@\n a\n-b\n\\ No newline at end of file\n+b\n";
    stage_patch(r.p(), patch, false, &[]).unwrap();
    assert_eq!(staged_bytes(&r.dir, ":f.txt"), b"a\nb\n");
    let rest = file_diff_side(r.p(), "f.txt", false, &[]).unwrap();
    let kinds: Vec<(&str, &str)> = rest
        .hunks
        .iter()
        .flat_map(|h| h.lines.iter())
        .map(|l| (l.kind.as_str(), l.content.as_str()))
        .collect();
    assert_eq!(
        kinds,
        vec![("context", "a"), ("context", "b"), ("add", "c")]
    );
}

#[test]
fn unstaging_a_block_with_a_no_newline_line_restores_the_head_bytes() {
    let r = no_newline_repo("nonl-unstage");
    sh(&r.dir, &["add", "f.txt"]);
    stage_patch(r.p(), NO_NEWLINE_PATCH, true, &[]).unwrap();
    assert_eq!(staged_bytes(&r.dir, ":f.txt"), NO_NEWLINE_HEAD);
    assert_eq!(fs::read(r.dir.join("f.txt")).unwrap(), NO_NEWLINE_WORK);
}

#[test]
fn the_unexpanded_selection_would_corrupt_the_index() {
    // Documents why the UI expands the selection: `-b` kept as context with its marker, then `+c`.
    let r = no_newline_repo("nonl-hazard");
    let bad = "diff --git a/f.txt b/f.txt\n--- a/f.txt\n+++ b/f.txt\n@@ -1,2 +1,3 @@\n a\n b\n\\ No newline at end of file\n+c\n";
    if stage_patch(r.p(), bad, false, &[]).is_ok() {
        assert_ne!(staged_bytes(&r.dir, ":f.txt"), NO_NEWLINE_WORK);
    }
}

#[test]
fn a_replaced_last_line_without_a_newline_on_both_sides_stages_cleanly() {
    let r = Repo::new("nonl-both");
    r.commit("f.txt", b"a\nb");
    fs::write(r.dir.join("f.txt"), b"a\nB").unwrap();
    let patch = "diff --git a/f.txt b/f.txt\n--- a/f.txt\n+++ b/f.txt\n@@ -1,2 +1,2 @@\n a\n-b\n\\ No newline at end of file\n+B\n\\ No newline at end of file\n";
    stage_patch(r.p(), patch, false, &[]).unwrap();
    assert_eq!(staged_bytes(&r.dir, ":f.txt"), b"a\nB");
}

// --- Names git would quote -------------------------------------------------------------------------------------

#[test]
fn unicode_and_spaced_names_diff_and_stage_by_patch() {
    let r = Repo::new("unicode-names");
    for name in [
        "caf\u{e9}.txt",
        "my file.txt",
        "\u{65e5}\u{672c}\u{8a9e} x.txt",
    ] {
        r.commit(name, b"a\nb\nc\n");
        fs::write(r.dir.join(name), b"a\nB\nc\n").unwrap();
        let diff = file_diff_side(r.p(), name, false, &[]).unwrap();
        assert_eq!(diff.hunks.len(), 1, "diff of {name}");
        // The patch is written the way the Dart builder writes it: unquoted unless the name needs C quotes.
        let patch = format!(
            "diff --git a/{name} b/{name}\n--- a/{name}\n+++ b/{name}\n@@ -1,3 +1,3 @@\n a\n-b\n+B\n c\n"
        );
        stage_patch(r.p(), &patch, false, &[]).unwrap();
        assert_eq!(
            staged_bytes(&r.dir, &format!(":{name}")),
            b"a\nB\nc\n",
            "{name}"
        );
        stage_patch(r.p(), &patch, true, &[]).unwrap();
        assert_eq!(
            staged_bytes(&r.dir, &format!(":{name}")),
            b"a\nb\nc\n",
            "{name} unstaged"
        );
        let staged = file_diff_side(r.p(), name, true, &[]).unwrap();
        assert!(staged.hunks.is_empty(), "{name} has nothing staged");
    }
}

#[test]
fn quoted_header_names_apply_through_stage_patch() {
    // Tab, quote and backslash cannot be in a Windows file name, so this runs elsewhere only. Git reads the
    // C-quoted names the Dart builder writes for them.
    if cfg!(windows) {
        return;
    }
    let r = Repo::new("quoted-names");
    let name = "q\"t\tb\\s.txt";
    let quoted = r#"q\"t\tb\\s.txt"#;
    r.commit(name, b"a\nb\nc\n");
    fs::write(r.dir.join(name), b"a\nB\nc\n").unwrap();
    let patch = format!(
        "diff --git \"a/{quoted}\" \"b/{quoted}\"\n--- \"a/{quoted}\"\n+++ \"b/{quoted}\"\n@@ -1,3 +1,3 @@\n a\n-b\n+B\n c\n"
    );
    stage_patch(r.p(), &patch, false, &[]).unwrap();
    assert_eq!(staged_bytes(&r.dir, &format!(":{name}")), b"a\nB\nc\n");
    let diff = file_diff_side(r.p(), name, false, &[]).unwrap();
    assert!(diff.hunks.is_empty());
}

#[test]
fn blank_context_lines_survive_suppress_blank_empty() {
    let r = Repo::new("blank-ctx");
    r.commit("f.txt", b"a\n\nb\n");
    fs::write(r.dir.join("f.txt"), b"a\n\nB\n").unwrap();
    // The user's own config must not strip the space from the blank context line.
    sh(&r.dir, &["config", "diff.suppressBlankEmpty", "true"]);
    let diff = file_diff_side(r.p(), "f.txt", false, &[]).unwrap();
    let blank = diff.hunks[0]
        .lines
        .iter()
        .find(|l| l.kind == "context" && l.content.is_empty());
    assert!(
        blank.is_some(),
        "the blank line is a context row: {:?}",
        diff.hunks[0].lines
    );
    let patch =
        "diff --git a/f.txt b/f.txt\n--- a/f.txt\n+++ b/f.txt\n@@ -1,3 +1,3 @@\n a\n \n-b\n+B\n";
    stage_patch(r.p(), patch, false, &[]).unwrap();
    assert_eq!(staged_bytes(&r.dir, ":f.txt"), b"a\n\nB\n");
}

#[test]
fn unstaging_one_line_next_to_a_no_newline_block_matches_the_dart_patches() {
    // Index "a\nb\nc\n" over HEAD "a\nb": the patches the UI writes when only `+c`, or only `+b`, is picked to unstage.
    let only_c = "diff --git a/f.txt b/f.txt\n--- a/f.txt\n+++ b/f.txt\n@@ -1,2 +1,3 @@\n a\n b\n+c\n";
    let only_b = "diff --git a/f.txt b/f.txt\n--- a/f.txt\n+++ b/f.txt\n@@ -1,2 +1,3 @@\n a\n+b\n c\n";
    let r = no_newline_repo("nonl-unstage-one");
    sh(&r.dir, &["add", "f.txt"]);
    stage_patch(r.p(), only_c, true, &[]).unwrap();
    assert_eq!(staged_bytes(&r.dir, ":f.txt"), b"a\nb\n");
    let r = no_newline_repo("nonl-unstage-b");
    sh(&r.dir, &["add", "f.txt"]);
    stage_patch(r.p(), only_b, true, &[]).unwrap();
    assert_eq!(staged_bytes(&r.dir, ":f.txt"), b"a\nc\n");
}
