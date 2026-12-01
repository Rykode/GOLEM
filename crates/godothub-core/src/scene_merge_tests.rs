use super::*;

const BASE: &str = "[gd_scene load_steps=4 format=3 uid=\"uid://abc\"]

[ext_resource type=\"Texture2D\" path=\"res://icon.png\" id=\"1_aaa\"]
[ext_resource type=\"Script\" path=\"res://player.gd\" id=\"2_bbb\"]

[sub_resource type=\"RectangleShape2D\" id=\"RectangleShape2D_x1\"]
size = Vector2(10, 10)

[node name=\"Level\" type=\"Node2D\"]

[node name=\"Player\" type=\"CharacterBody2D\" parent=\".\" groups=[\"hero\"]]
position = Vector2(0, 0)
script = ExtResource(\"2_bbb\")

[node name=\"Sprite\" type=\"Sprite2D\" parent=\"Player\"]
texture = ExtResource(\"1_aaa\")
scale = Vector2(1, 1)

[node name=\"Shape\" type=\"CollisionShape2D\" parent=\"Player\"]
shape = SubResource(\"RectangleShape2D_x1\")

[node name=\"Enemy\" type=\"Node2D\" parent=\".\"]
health = 3

[connection signal=\"ready\" from=\"Player\" to=\".\" method=\"_on_ready\"]
";

const ENEMY: &str = "[node name=\"Enemy\" type=\"Node2D\" parent=\".\"]\nhealth = 3\n\n";

fn edit(base: &str, from: &str, to: &str) -> String {
    assert!(base.contains(from), "{from} not in base");
    base.replacen(from, to, 1)
}

fn merged(base: &str, ours: &str, theirs: &str) -> (SceneMerge, Option<GodotDoc>) {
    let m = preview_texts(Some(base), ours, theirs);
    let (b, o, t) = parse_all(Some(base), ours, theirs).unwrap();
    let doc = merge_docs(b.as_ref(), &o, &t, &[]).ok().map(|m| m.doc);
    (m, doc)
}

fn res(path: &str, key: Option<&str>, choice: MergeChoice, custom: Option<&str>) -> Resolution {
    Resolution { path: path.into(), key: key.map(str::to_string), choice, custom: custom.map(str::to_string) }
}

fn prop<'a>(d: &'a GodotDoc, node: &str, key: &str) -> Option<&'a str> {
    d.nodes.iter().find(|n| node_key(n) == node)?.props.iter().find(|(k, _)| k == key).map(|(_, v)| v.as_str())
}

fn apply(base: &str, ours: &str, theirs: &str, r: &[Resolution]) -> Result<GodotDoc, String> {
    let text = apply_texts(Some(base), ours, theirs, r)?;
    Ok(godot_text::parse(&text).unwrap())
}

#[test]
fn non_overlapping_node_edits_auto_resolve() {
    let ours = edit(BASE, "position = Vector2(0, 0)", "position = Vector2(5, 5)");
    let theirs = edit(&edit(BASE, "scale = Vector2(1, 1)", "scale = Vector2(2, 2)"), "health = 3", "health = 9");
    let (m, doc) = merged(BASE, &ours, &theirs);
    assert!(m.fallback_reason.is_none(), "{m:?}");
    assert!(m.conflicts.is_empty(), "{m:?}");
    let names: Vec<_> = m.auto_resolved.iter().map(|n| n.path.clone()).collect();
    assert_eq!(names, vec!["Player/Sprite", "Enemy"]);
    let d = doc.unwrap();
    assert_eq!(prop(&d, "Player", "position"), Some("Vector2(5, 5)"));
    assert_eq!(prop(&d, "Player/Sprite", "scale"), Some("Vector2(2, 2)"));
    assert_eq!(prop(&d, "Enemy", "health"), Some("9"));
    let text = apply_texts(Some(BASE), &ours, &theirs, &[]).unwrap();
    assert!(godot_text::parse(&text).is_ok());
}

#[test]
fn same_property_different_value_is_a_conflict_with_all_three_values() {
    let ours = edit(BASE, "health = 3", "health = 5");
    let theirs = edit(BASE, "health = 3", "health = 9");
    let (m, _) = merged(BASE, &ours, &theirs);
    assert_eq!(m.conflicts.len(), 1, "{m:?}");
    let c = &m.conflicts[0];
    assert_eq!((c.path.as_str(), c.key.as_deref(), c.kind), ("Enemy", Some("health"), ConflictKind::Property));
    assert_eq!((c.ours.as_deref(), c.theirs.as_deref(), c.base.as_deref()), (Some("5"), Some("9"), Some("3")));
    assert_eq!(c.theirs_raw.as_deref(), Some("9"));
}

#[test]
fn same_property_same_value_is_not_a_conflict() {
    let ours = edit(BASE, "health = 3", "health = 5");
    let (m, _) = merged(BASE, &ours, &ours);
    assert!(m.conflicts.is_empty());
}

#[test]
fn a_property_changed_by_one_side_and_removed_by_the_other_conflicts() {
    let ours = edit(BASE, "health = 3", "health = 5");
    let theirs = edit(BASE, "health = 3\n", "");
    let (m, _) = merged(BASE, &ours, &theirs);
    assert_eq!(m.conflicts.len(), 1, "{m:?}");
    assert_eq!(m.conflicts[0].theirs, None);
}

#[test]
fn both_add_a_node_with_the_same_name_and_different_content_conflicts() {
    let ours = format!("{BASE}\n[node name=\"Boss\" type=\"Node2D\" parent=\".\"]\nhealth = 10\n");
    let theirs = format!("{BASE}\n[node name=\"Boss\" type=\"Node2D\" parent=\".\"]\nhealth = 99\n");
    let (m, _) = merged(BASE, &ours, &theirs);
    assert_eq!(m.conflicts.len(), 1, "{m:?}");
    assert_eq!((m.conflicts[0].path.as_str(), m.conflicts[0].key.clone(), m.conflicts[0].kind), ("Boss", None, ConflictKind::Node));
    let d = apply(BASE, &ours, &theirs, &[res("Boss", None, MergeChoice::Theirs, None)]).unwrap();
    assert_eq!(prop(&d, "Boss", "health"), Some("99"));
    let d = apply(BASE, &ours, &theirs, &[res("Boss", None, MergeChoice::Ours, None)]).unwrap();
    assert_eq!(prop(&d, "Boss", "health"), Some("10"));
}

#[test]
fn both_add_the_same_node_with_the_same_content_is_fine() {
    let ours = format!("{BASE}\n[node name=\"Boss\" type=\"Node2D\" parent=\".\"]\nhealth = 10\n");
    let (m, d) = merged(BASE, &ours, &ours);
    assert!(m.conflicts.is_empty());
    assert_eq!(d.unwrap().nodes.iter().filter(|n| n.name == "Boss").count(), 1);
}

#[test]
fn one_side_deletes_a_node_the_other_edits_conflicts() {
    let ours = edit(BASE, ENEMY, "");
    let theirs = edit(BASE, "health = 3", "health = 9");
    let (m, _) = merged(BASE, &ours, &theirs);
    assert_eq!(m.conflicts.len(), 1, "{m:?}");
    let c = &m.conflicts[0];
    assert_eq!((c.path.as_str(), c.kind, c.ours.clone()), ("Enemy", ConflictKind::Node, None));
    assert!(c.theirs.as_deref().unwrap().contains("health = 9"));
    let d = apply(BASE, &ours, &theirs, &[res("Enemy", None, MergeChoice::Theirs, None)]).unwrap();
    assert_eq!(prop(&d, "Enemy", "health"), Some("9"));
    let d = apply(BASE, &ours, &theirs, &[res("Enemy", None, MergeChoice::Ours, None)]).unwrap();
    assert!(!d.nodes.iter().any(|n| n.name == "Enemy"));
}

#[test]
fn a_node_deleted_on_one_side_and_untouched_on_the_other_is_deleted() {
    let theirs = edit(BASE, ENEMY, "");
    let ours = edit(BASE, "scale = Vector2(1, 1)", "scale = Vector2(3, 3)");
    let (m, d) = merged(BASE, &ours, &theirs);
    assert!(m.conflicts.is_empty(), "{m:?}");
    let d = d.unwrap();
    assert!(!d.nodes.iter().any(|n| n.name == "Enemy"));
    assert_eq!(prop(&d, "Player/Sprite", "scale"), Some("Vector2(3, 3)"));
    assert!(m.auto_resolved.iter().any(|n| n.path == "Enemy"));
}

#[test]
fn renumbered_resource_ids_do_not_conflict_or_change_anything() {
    let theirs = BASE.replace("1_aaa", "7_zzz").replace("2_bbb", "9_yyy").replace("RectangleShape2D_x1", "RectangleShape2D_q9");
    let ours = edit(BASE, "health = 3", "health = 5");
    let (m, d) = merged(BASE, &ours, &theirs);
    assert!(m.conflicts.is_empty(), "{m:?}");
    assert!(m.auto_resolved.is_empty() && m.auto_resources.is_empty(), "{m:?}");
    let text = godot_text::serialize(&d.unwrap());
    assert_eq!(text, ours);
}

#[test]
fn theirs_edits_after_renumbering_land_on_ours_ids() {
    let renumbered = BASE.replace("1_aaa", "7_zzz").replace("RectangleShape2D_x1", "RectangleShape2D_q9");
    let theirs = edit(&renumbered, "scale = Vector2(1, 1)", "scale = Vector2(2, 2)");
    let theirs = edit(&theirs, "size = Vector2(10, 10)", "size = Vector2(32, 32)");
    let ours = edit(BASE, "health = 3", "health = 5");
    let d = apply(BASE, &ours, &theirs, &[]).unwrap();
    assert_eq!(prop(&d, "Player/Sprite", "scale"), Some("Vector2(2, 2)"));
    assert_eq!(prop(&d, "Player/Sprite", "texture"), Some("ExtResource(\"1_aaa\")"));
    assert_eq!(prop(&d, "Player/Shape", "shape"), Some("SubResource(\"RectangleShape2D_x1\")"));
    assert_eq!(d.sub_resources[0].props[0].1, "Vector2(32, 32)");
    assert_eq!(d.sub_resources.len(), 1);
    assert_eq!(d.ext_resources.len(), 2);
}

#[test]
fn a_new_resource_and_the_node_using_it_come_over_with_a_free_id() {
    let script = "[ext_resource type=\"Script\" path=\"res://player.gd\" id=\"2_bbb\"]";
    let ours = edit(BASE, script, &format!("{script}\n[ext_resource type=\"Texture2D\" path=\"res://ours.png\" id=\"3_new\"]"));
    let theirs = edit(BASE, script, &format!("{script}\n[ext_resource type=\"Texture2D\" path=\"res://theirs.png\" id=\"3_new\"]"));
    let theirs = edit(&theirs, "[connection", "[node name=\"Extra\" type=\"Sprite2D\" parent=\"Player\"]\ntexture = ExtResource(\"3_new\")\n\n[connection");
    let d = apply(BASE, &ours, &theirs, &[]).unwrap();
    let tex = prop(&d, "Player/Extra", "texture").unwrap();
    let id = tex.trim_start_matches("ExtResource(\"").trim_end_matches("\")");
    let e = d.ext_resources.iter().find(|e| e.id == id).unwrap();
    assert_eq!(e.path, "res://theirs.png");
    assert_ne!(id, "3_new");
    assert!(d.ext_resources.iter().any(|e| e.path == "res://ours.png" && e.id == "3_new"));
    assert_eq!(d.header.load_steps, Some(5));
}

#[test]
fn a_new_sub_resource_comes_over_with_the_node_that_uses_it() {
    let theirs = edit(
        BASE,
        "[node name=\"Enemy\"",
        "[sub_resource type=\"CircleShape2D\" id=\"CircleShape2D_n1\"]\nradius = 4.0\n\n[node name=\"Hit\" type=\"CollisionShape2D\" parent=\".\"]\nshape = SubResource(\"CircleShape2D_n1\")\n\n[node name=\"Enemy\"",
    );
    // the sub resource section sits among the nodes in this fixture; move it to the sub resource block
    let theirs = theirs.replace(
        "[sub_resource type=\"CircleShape2D\" id=\"CircleShape2D_n1\"]\nradius = 4.0\n\n[node name=\"Hit\"",
        "[node name=\"Hit\"",
    );
    let theirs = edit(
        &theirs,
        "size = Vector2(10, 10)\n",
        "size = Vector2(10, 10)\n\n[sub_resource type=\"CircleShape2D\" id=\"CircleShape2D_n1\"]\nradius = 4.0\n",
    );
    let ours = edit(BASE, "health = 3", "health = 5");
    let d = apply(BASE, &ours, &theirs, &[]).unwrap();
    assert!(d.sub_resources.iter().any(|s| s.type_ == "CircleShape2D"));
    assert_eq!(prop(&d, "Hit", "shape"), Some("SubResource(\"CircleShape2D_n1\")"));
}

#[test]
fn sub_resource_properties_merge_and_conflict_like_node_properties() {
    let base = edit(BASE, "size = Vector2(10, 10)", "size = Vector2(10, 10)\nextra = 1");
    let ours = edit(&base, "extra = 1", "extra = 2");
    let theirs = edit(&base, "size = Vector2(10, 10)", "size = Vector2(1, 1)");
    let (m, _) = merged(&base, &ours, &theirs);
    assert!(m.conflicts.is_empty(), "{m:?}");
    let theirs2 = edit(&base, "extra = 1", "extra = 3");
    let (m, _) = merged(&base, &ours, &theirs2);
    assert_eq!(m.conflicts.len(), 1);
    assert_eq!(m.conflicts[0].kind, ConflictKind::SubResource);
    assert_eq!(m.conflicts[0].path, "sub:RectangleShape2D_x1");
}

#[test]
fn connections_merge_as_sets() {
    let c1 = "[connection signal=\"hit\" from=\"Enemy\" to=\".\" method=\"_on_hit\"]\n";
    let c2 = "[connection signal=\"done\" from=\"Player\" to=\".\" method=\"_on_done\"]\n";
    let ours = format!("{BASE}{c1}");
    let theirs = format!("{BASE}{c2}");
    let d = apply(BASE, &ours, &theirs, &[]).unwrap();
    assert_eq!(d.connections.len(), 3);
    let d = apply(BASE, &ours, &ours, &[]).unwrap();
    assert_eq!(d.connections.len(), 2);
    let theirs_rm = edit(BASE, "[connection signal=\"ready\" from=\"Player\" to=\".\" method=\"_on_ready\"]\n", "");
    let d = apply(BASE, &ours, &theirs_rm, &[]).unwrap();
    assert_eq!(d.connections.len(), 1);
    assert_eq!(d.connections[0].signal, "hit");
}

#[test]
fn connection_flags_changed_differently_conflict() {
    let ours = edit(BASE, "method=\"_on_ready\"]", "method=\"_on_ready\" flags=1]");
    let theirs = edit(BASE, "method=\"_on_ready\"]", "method=\"_on_ready\" flags=3]");
    let (m, _) = merged(BASE, &ours, &theirs);
    assert_eq!(m.conflicts.len(), 1, "{m:?}");
    assert_eq!(m.conflicts[0].kind, ConflictKind::Connection);
    assert_eq!(m.conflicts[0].key.as_deref(), Some("flags"));
}

#[test]
fn groups_combine_as_sets() {
    let ours = edit(BASE, "groups=[\"hero\"]", "groups=[\"hero\", \"saved\"]");
    let theirs = edit(BASE, "groups=[\"hero\"]", "groups=[\"hero\", \"alive\"]");
    let d = apply(BASE, &ours, &theirs, &[]).unwrap();
    let p = d.nodes.iter().find(|n| n.name == "Player").unwrap();
    assert_eq!(p.groups, vec!["hero", "saved", "alive"]);
}

#[test]
fn node_type_changed_on_both_sides_conflicts_on_the_type() {
    let ours = edit(BASE, "type=\"Node2D\" parent=\".\"]\nhealth", "type=\"Node3D\" parent=\".\"]\nhealth");
    let theirs = edit(BASE, "type=\"Node2D\" parent=\".\"]\nhealth", "type=\"Area2D\" parent=\".\"]\nhealth");
    let (m, _) = merged(BASE, &ours, &theirs);
    assert_eq!(m.conflicts.len(), 1, "{m:?}");
    assert_eq!(m.conflicts[0].key.as_deref(), Some("@type"));
}

#[test]
fn header_uid_conflicts_are_reported() {
    let ours = edit(BASE, "uid://abc", "uid://one");
    let theirs = edit(BASE, "uid://abc", "uid://two");
    let (m, _) = merged(BASE, &ours, &theirs);
    assert_eq!(m.conflicts.len(), 1, "{m:?}");
    assert_eq!((m.conflicts[0].path.as_str(), m.conflicts[0].key.as_deref(), m.conflicts[0].kind), ("header", Some("uid"), ConflictKind::Header));
    let d = apply(BASE, &ours, &theirs, &[res("header", Some("uid"), MergeChoice::Theirs, None)]).unwrap();
    assert_eq!(d.header.uid.as_deref(), Some("uid://two"));
}

#[test]
fn malformed_and_too_large_input_falls_back() {
    let m = preview_texts(Some(BASE), "[node\nnot a scene", BASE);
    assert!(m.fallback_reason.as_deref().unwrap().starts_with("ours:"), "{m:?}");
    let big = format!("{BASE}\n[node name=\"Big\" type=\"Node\" parent=\".\"]\nblob = \"{}\"\n", "x".repeat(godot_text::MAX_BYTES));
    let m = preview_texts(Some(BASE), BASE, &big);
    assert!(m.fallback_reason.as_deref().unwrap().contains("too large"), "{m:?}");
    assert!(apply_texts(Some(BASE), BASE, &big, &[]).is_err());
}

#[test]
fn unknown_sections_that_differ_fall_back() {
    let a = format!("{BASE}\n[something_new]\nx = 1\n");
    let b = format!("{BASE}\n[something_new]\nx = 2\n");
    let m = preview_texts(Some(BASE), &a, &b);
    assert!(m.fallback_reason.is_some());
}

#[test]
fn add_add_without_a_base_merges_identical_nodes_and_conflicts_on_the_rest() {
    let theirs = edit(BASE, "health = 3", "health = 4");
    let m = preview_texts(None, BASE, &theirs);
    assert!(m.fallback_reason.is_none(), "{m:?}");
    assert_eq!(m.conflicts.len(), 1, "{m:?}");
    assert_eq!(m.conflicts[0].path, "Enemy");
    let text = apply_texts(None, BASE, &theirs, &[res("Enemy", None, MergeChoice::Theirs, None)]).unwrap();
    assert!(text.contains("health = 4"));
}

#[test]
fn apply_needs_every_conflict_resolved() {
    let ours = edit(BASE, "health = 3", "health = 5");
    let theirs = edit(BASE, "health = 3", "health = 9");
    assert!(apply_texts(Some(BASE), &ours, &theirs, &[]).unwrap_err().contains("not resolved"));
    let d = apply(BASE, &ours, &theirs, &[res("Enemy", Some("health"), MergeChoice::Theirs, None)]).unwrap();
    assert_eq!(prop(&d, "Enemy", "health"), Some("9"));
    let d = apply(BASE, &ours, &theirs, &[res("Enemy", Some("health"), MergeChoice::Custom, Some("7"))]).unwrap();
    assert_eq!(prop(&d, "Enemy", "health"), Some("7"));
    let d = apply(BASE, &ours, &theirs, &[res("Enemy", Some("health"), MergeChoice::Ours, None)]).unwrap();
    assert_eq!(prop(&d, "Enemy", "health"), Some("5"));
}

#[test]
fn a_custom_value_cannot_smuggle_in_a_section_or_be_empty() {
    let ours = edit(BASE, "health = 3", "health = 5");
    let theirs = edit(BASE, "health = 3", "health = 9");
    let evil = "1\n\n[node name=\"Evil\" type=\"Node\" parent=\".\"]\nx = 2";
    let r = [res("Enemy", Some("health"), MergeChoice::Custom, Some(evil))];
    assert!(apply_texts(Some(BASE), &ours, &theirs, &r).is_err());
    let r = [res("Enemy", Some("health"), MergeChoice::Custom, Some("  "))];
    assert!(apply_texts(Some(BASE), &ours, &theirs, &r).is_err());
    let r = [res("Enemy", Some("health"), MergeChoice::Custom, None)];
    assert!(apply_texts(Some(BASE), &ours, &theirs, &r).is_err());
}

#[test]
fn custom_is_refused_for_whole_nodes() {
    let ours = format!("{BASE}\n[node name=\"Boss\" type=\"Node2D\" parent=\".\"]\nhealth = 10\n");
    let theirs = format!("{BASE}\n[node name=\"Boss\" type=\"Node2D\" parent=\".\"]\nhealth = 99\n");
    assert!(apply_texts(Some(BASE), &ours, &theirs, &[res("Boss", None, MergeChoice::Custom, Some("x"))]).is_err());
}

#[test]
fn a_node_added_under_a_deleted_parent_cannot_be_merged() {
    let ours = format!("{BASE}\n[node name=\"Hat\" type=\"Node2D\" parent=\"Enemy\"]\n");
    let theirs = edit(BASE, ENEMY, "");
    let m = preview_texts(Some(BASE), &ours, &theirs);
    assert!(m.fallback_reason.as_deref().unwrap().contains("no parent"), "{m:?}");
}

#[test]
fn crlf_and_godot_3_files_merge_and_keep_their_style() {
    let gd3 = "[gd_scene load_steps=2 format=2]\r\n\r\n[ext_resource path=\"res://a.png\" type=\"Texture\" id=1]\r\n\r\n[node name=\"R\" type=\"Node2D\"]\r\n\r\n[node name=\"S\" type=\"Sprite\" parent=\".\"]\r\ntexture = ExtResource( 1 )\r\nrotation = 1.0\r\n\r\n[node name=\"T\" type=\"Node2D\" parent=\".\"]\r\nz_index = 1\r\n";
    let ours = edit(gd3, "rotation = 1.0", "rotation = 2.0");
    let theirs = edit(gd3, "z_index = 1", "z_index = 4");
    let text = apply_texts(Some(gd3), &ours, &theirs, &[]).unwrap();
    assert!(text.contains("rotation = 2.0\r\n") && text.contains("z_index = 4\r\n"), "{text:?}");
    assert!(!text.replace("\r\n", "").contains('\n'));
}

#[test]
fn godot_3_numeric_resource_ids_stay_unique_when_a_resource_comes_over() {
    let gd3 = "[gd_scene load_steps=2 format=2]\n\n[ext_resource path=\"res://a.png\" type=\"Texture\" id=1]\n\n[node name=\"R\" type=\"Node2D\"]\n\n[node name=\"S\" type=\"Sprite\" parent=\".\"]\ntexture = ExtResource( 1 )\n";
    let ours = edit(gd3, "[ext_resource path=\"res://a.png\" type=\"Texture\" id=1]", "[ext_resource path=\"res://a.png\" type=\"Texture\" id=1]\n[ext_resource path=\"res://c.png\" type=\"Texture\" id=2]");
    let theirs = edit(gd3, "[ext_resource path=\"res://a.png\" type=\"Texture\" id=1]", "[ext_resource path=\"res://a.png\" type=\"Texture\" id=1]\n[ext_resource path=\"res://b.png\" type=\"Texture\" id=2]");
    let theirs = format!("{theirs}\n[node name=\"U\" type=\"Sprite\" parent=\".\"]\ntexture = ExtResource( 2 )\n");
    let text = apply_texts(Some(gd3), &ours, &theirs, &[]).unwrap();
    let d = godot_text::parse(&text).unwrap();
    assert_eq!(d.ext_resources.len(), 3);
    let u = prop(&d, "U", "texture").unwrap();
    assert_eq!(u, "ExtResource(3)", "{text}");
    assert_eq!(d.ext_resources.iter().find(|e| e.id == "3").unwrap().path, "res://b.png");
}

#[test]
fn a_tres_body_merges_by_property() {
    let base = "[gd_resource type=\"Resource\" format=3]\n\n[resource]\na = 1\nb = 2\n";
    let ours = edit(base, "a = 1", "a = 10");
    let theirs = edit(base, "b = 2", "b = 20");
    let text = apply_texts(Some(base), &ours, &theirs, &[]).unwrap();
    assert!(text.contains("a = 10") && text.contains("b = 20"));
    let theirs = edit(base, "a = 1", "a = 11");
    let m = preview_texts(Some(base), &ours, &theirs);
    assert_eq!((m.conflicts[0].path.as_str(), m.conflicts[0].kind), ("resource", ConflictKind::Resource));
}

#[test]
fn nodes_added_by_theirs_go_after_their_parents_other_children() {
    let theirs = edit(BASE, "[node name=\"Enemy\"", "[node name=\"Wing\" type=\"Node2D\" parent=\"Player\"]\n\n[node name=\"Enemy\"");
    let ours = edit(BASE, "health = 3", "health = 5");
    let d = apply(BASE, &ours, &theirs, &[]).unwrap();
    let order: Vec<_> = d.nodes.iter().map(node_key).collect();
    assert_eq!(order, vec![".", "Player", "Player/Sprite", "Player/Shape", "Player/Wing", "Enemy"]);
}

#[test]
fn rewrite_refs_ignores_text_inside_strings() {
    let out = rewrite_refs("[ExtResource(\"a\"), \"ExtResource(\\\"a\\\")\", SubResource( 3 )]", &mut |ext, id| {
        Some(if ext { format!("e{id}") } else { format!("{}", id.parse::<u32>().unwrap() + 1) })
    });
    assert_eq!(out, "[ExtResource(\"ea\"), \"ExtResource(\\\"a\\\")\", SubResource(4)]");
}

#[test]
fn ids_are_made_unique() {
    let used: HashSet<String> = ["1", "2", "a"].iter().map(|s| s.to_string()).collect();
    assert_eq!(fresh_id(&used, "9"), "9");
    assert_eq!(fresh_id(&used, "2"), "3");
    assert_eq!(fresh_id(&used, "a"), "a_2");
}
