use super::*;
use std::fs;
use std::path::{Path, PathBuf};

const CFG: [&str; 8] = ["-c", "user.name=t", "-c", "user.email=t@t", "-c", "commit.gpgsign=false", "-c", "core.autocrlf=false"];

fn run_git(dir: &Path, args: &[&str]) -> crate::error::AppResult<String> {
    let all: Vec<&str> = CFG.iter().copied().chain(args.iter().copied()).collect();
    crate::git_helpers::git_cmd(dir.to_str().unwrap(), all)
}

fn sh(dir: &Path, args: &[&str]) -> String {
    run_git(dir, args).unwrap()
}

fn try_sh(dir: &Path, args: &[&str]) -> bool {
    run_git(dir, args).is_ok()
}

struct Repo {
    root: PathBuf,
    dir: PathBuf,
}

impl Repo {
    fn new(name: &str) -> Repo {
        let root = std::env::temp_dir().join(format!("godothub-scenemerge-{name}-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        let dir = root.join("repo");
        fs::create_dir_all(&dir).unwrap();
        sh(&dir, &["init", "-q", "-b", "main"]);
        Repo { root, dir }
    }
    fn p(&self) -> String {
        self.dir.to_str().unwrap().to_string()
    }
    fn write(&self, file: &str, body: &str) {
        fs::write(self.dir.join(file), body).unwrap();
    }
    fn read(&self, file: &str) -> String {
        fs::read_to_string(self.dir.join(file)).unwrap()
    }
    fn commit(&self, msg: &str) {
        sh(&self.dir, &["add", "-A"]);
        sh(&self.dir, &["commit", "-q", "-m", msg]);
    }
}

impl Drop for Repo {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.root);
    }
}

const BASE: &str = "[gd_scene format=3]\n\n[node name=\"Level\" type=\"Node2D\"]\n\n[node name=\"A\" type=\"Node2D\" parent=\".\"]\nposition = Vector2(0, 0)\nrotation = 0.0\nscale = Vector2(1, 1)\n";

/// main edits `position`, feature edits `rotation`: adjacent lines, so git itself reports a text conflict.
fn conflicted(name: &str, main_pos: &str, feature_rot: &str, feature_pos: Option<&str>) -> Repo {
    let r = Repo::new(name);
    r.write("level.tscn", BASE);
    r.commit("base");
    sh(&r.dir, &["checkout", "-q", "-b", "feature"]);
    let mut f = BASE.replace("rotation = 0.0", &format!("rotation = {feature_rot}"));
    if let Some(p) = feature_pos {
        f = f.replace("position = Vector2(0, 0)", &format!("position = {p}"));
    }
    r.write("level.tscn", &f);
    r.commit("feature");
    sh(&r.dir, &["checkout", "-q", "main"]);
    r.write("level.tscn", &BASE.replace("position = Vector2(0, 0)", &format!("position = {main_pos}")));
    r.commit("main");
    assert!(!try_sh(&r.dir, &["merge", "feature"]), "the text merge was expected to conflict");
    r
}

fn pick(path: &str, key: Option<&str>, choice: MergeChoice, custom: Option<&str>) -> Resolution {
    Resolution { path: path.into(), key: key.map(str::to_string), choice, custom: custom.map(str::to_string) }
}

#[test]
fn two_branches_editing_different_properties_of_one_node_merge_cleanly() {
    let r = conflicted("clean", "Vector2(5, 5)", "1.5", None);
    assert!(r.read("level.tscn").contains("<<<<<<<"));
    assert!(!sh(&r.dir, &["ls-files", "-u"]).is_empty());
    let m = preview_sync(&r.p(), "level.tscn");
    assert!(m.fallback_reason.is_none(), "{m:?}");
    assert!(m.conflicts.is_empty(), "{m:?}");
    assert_eq!(m.auto_resolved.len(), 1);
    assert_eq!(m.auto_resolved[0].props[0].key, "rotation");

    apply_sync(&r.p(), "level.tscn", &[]).unwrap();
    let text = r.read("level.tscn");
    assert!(text.contains("position = Vector2(5, 5)") && text.contains("rotation = 1.5"), "{text}");
    assert!(!text.contains("<<<<<<<"));
    assert!(godot_text::parse(&text).is_ok());
    assert_eq!(sh(&r.dir, &["ls-files", "-u"]), "", "the merge state should be resolved");
    assert_eq!(sh(&r.dir, &["diff", "--name-only", "--diff-filter=U"]), "");

    let backups: Vec<_> = fs::read_dir(r.dir.join(".godothub").join("merge-backup")).unwrap().map(|e| e.unwrap().path()).collect();
    assert_eq!(backups.len(), 1);
    assert!(backups[0].file_name().unwrap().to_string_lossy().ends_with("-level.tscn"));
    assert!(fs::read_to_string(&backups[0]).unwrap().contains("<<<<<<<"));
    // and the merge can be finished
    sh(&r.dir, &["commit", "-q", "--no-edit"]);
}

#[test]
fn two_branches_changing_the_same_property_conflict_and_apply_follows_the_choice() {
    let r = conflicted("clash", "Vector2(5, 5)", "1.5", Some("Vector2(9, 9)"));
    let m = preview_sync(&r.p(), "level.tscn");
    assert_eq!(m.conflicts.len(), 1, "{m:?}");
    assert_eq!((m.conflicts[0].path.as_str(), m.conflicts[0].key.as_deref()), ("A", Some("position")));
    assert_eq!(m.auto_resolved.len(), 1, "the rotation still merges on its own");

    let err = apply_sync(&r.p(), "level.tscn", &[]).unwrap_err();
    assert!(err.contains("not resolved"), "{err}");
    assert!(r.read("level.tscn").contains("<<<<<<<"), "nothing written");
    assert!(!r.dir.join(".godothub").exists(), "no backup before a valid result");

    apply_sync(&r.p(), "level.tscn", &[pick("A", Some("position"), MergeChoice::Custom, Some("Vector2(1, 2)"))]).unwrap();
    let text = r.read("level.tscn");
    assert!(text.contains("position = Vector2(1, 2)") && text.contains("rotation = 1.5"), "{text}");
    assert_eq!(sh(&r.dir, &["ls-files", "-u"]), "");
}

#[test]
fn a_file_that_is_not_conflicted_or_deleted_on_one_side_is_a_fallback() {
    let r = Repo::new("notconflicted");
    r.write("level.tscn", BASE);
    r.commit("base");
    let m = preview_sync(&r.p(), "level.tscn");
    assert!(m.fallback_reason.as_deref().unwrap().contains("not in a conflicted state"), "{m:?}");
    assert!(apply_sync(&r.p(), "level.tscn", &[]).is_err());
    assert!(preview_sync(&r.p(), "../level.tscn").fallback_reason.is_some());

    sh(&r.dir, &["checkout", "-q", "-b", "feature"]);
    fs::remove_file(r.dir.join("level.tscn")).unwrap();
    r.commit("delete");
    sh(&r.dir, &["checkout", "-q", "main"]);
    r.write("level.tscn", &BASE.replace("rotation = 0.0", "rotation = 2.0"));
    r.commit("edit");
    assert!(!try_sh(&r.dir, &["merge", "feature"]));
    let m = preview_sync(&r.p(), "level.tscn");
    assert!(m.fallback_reason.as_deref().unwrap().contains("deleted"), "{m:?}");
}

#[test]
fn a_custom_value_that_would_not_read_back_is_refused_and_nothing_is_written() {
    let r = conflicted("badtext", "Vector2(5, 5)", "1.5", Some("Vector2(9, 9)"));
    let before = r.read("level.tscn");
    let evil = "1\n[node name=\"X\" type=\"Node\" parent=\".\"]";
    assert!(apply_sync(&r.p(), "level.tscn", &[pick("A", Some("position"), MergeChoice::Custom, Some(evil))]).is_err());
    assert_eq!(r.read("level.tscn"), before);
    assert!(sh(&r.dir, &["ls-files", "-u"]).len() > 1);
}

#[test]
fn add_add_conflicts_have_no_base_and_still_merge() {
    let r = Repo::new("addadd");
    r.write("readme.txt", "x");
    r.commit("init");
    sh(&r.dir, &["checkout", "-q", "-b", "feature"]);
    r.write("n.tscn", &BASE.replace("rotation = 0.0", "rotation = 1.0"));
    r.commit("f");
    sh(&r.dir, &["checkout", "-q", "main"]);
    r.write("n.tscn", &BASE.replace("rotation = 0.0", "rotation = 2.0"));
    r.commit("m");
    assert!(!try_sh(&r.dir, &["merge", "feature"]));
    let m = preview_sync(&r.p(), "n.tscn");
    assert!(m.fallback_reason.is_none(), "{m:?}");
    assert_eq!(m.conflicts.len(), 1, "{m:?}");
    apply_sync(&r.p(), "n.tscn", &[pick("A", None, MergeChoice::Theirs, None)]).unwrap();
    assert!(r.read("n.tscn").contains("rotation = 1.0"));
    assert_eq!(sh(&r.dir, &["ls-files", "-u"]), "");
}
