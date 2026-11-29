use serde_json::json;
use std::{fs, io::Write};
use tempfile::TempDir;
use usage_lens_mac::{
    collector::{collect, Roots},
    folder_rules::{self, FolderRule},
    store,
    suggestions,
};

fn write_session(root: &std::path::Path, name: &str, cwd: &std::path::Path) {
    let mut file = fs::File::create(root.join(format!("{name}.jsonl"))).unwrap();
    writeln!(file, "{}", json!({"type":"session_meta","payload":{"id":name,"cwd":cwd,"base_instructions":"PRIVATE CONTENT"}})).unwrap();
    writeln!(file, "{}", json!({"type":"turn_context","payload":{"turn_id":"t","model":"m","cwd":cwd}})).unwrap();
    writeln!(file, "{}", json!({"type":"token_usage_record","payload":{"turn_id":"t","response_id":"r","usage":{"input_tokens":1,"output_tokens":1}}})).unwrap();
}

#[test]
fn rules_reclassify_available_metadata_without_overwriting_decisions_or_tokens() {
    let tmp = TempDir::new().unwrap();
    let sessions = tmp.path().join("sessions");
    fs::create_dir_all(&sessions).unwrap();
    let work = tmp.path().join("work");
    let company = work.join("creobe");
    let personal = work.join("afiringe");
    let school = work.join("hiraschoolmv");
    let unrelated = tmp.path().join("work-other");
    for p in [&company, &personal, &school, &unrelated] { fs::create_dir_all(p.join("project")).unwrap(); }
    let projects = [("company",company.join("company-project")),("private",personal.join("private-project")),("school",school.join("school-project")),("unknown",unrelated.join("unknown-project"))];
    for (name, path) in &projects { fs::create_dir_all(path).unwrap(); write_session(&sessions, name, path); }
    let roots = Roots { codex:sessions, archive:tmp.path().join("archive"), claude:tmp.path().join("claude") };
    let db=tmp.path().join("usage.sqlite");
    collect(&roots,&db).unwrap();
    let mut conn=store::open(&db).unwrap();
    let before:i64=conn.query_row("SELECT count(*) FROM events",[],|r|r.get(0)).unwrap();
    store::set_category(&conn,"project","codex","company-project","work").unwrap();
    let rules = vec![
        FolderRule {path:work.to_string_lossy().into(),category:"work".into()},
        FolderRule {path:personal.to_string_lossy().into(),category:"personal".into()},
        FolderRule {path:school.to_string_lossy().into(),category:"personal".into()},
    ];
    let first=folder_rules::save(&mut conn,&rules).unwrap();
    assert_eq!(first.revision,1);
    assert_eq!(first.category(&personal.join("private-project").to_string_lossy()).as_deref(),Some("personal"));
    assert_eq!(first.category(&unrelated.join("unknown-project").to_string_lossy()),None);
    assert_eq!(folder_rules::save(&mut conn,&rules).unwrap().revision,1); // no needless backfill
    drop(conn);
    collect(&roots,&db).unwrap();
    let conn=store::open(&db).unwrap();
    let suggestions=suggestions::list(&conn).unwrap();
    assert!(suggestions.iter().any(|s|s.choice.project=="private-project" && s.choice.category=="personal"));
    assert!(suggestions.iter().any(|s|s.choice.project=="school-project" && s.choice.category=="personal"));
    assert!(!suggestions.iter().any(|s|s.choice.project=="company-project")); // existing choice stays explicit
    assert!(!suggestions.iter().any(|s|s.choice.project=="unknown-project")); // parent-name prefix is not a match
    assert_eq!(conn.query_row("SELECT count(*) FROM events",[],|r|r.get::<_,i64>(0)).unwrap(),before);
    assert_eq!(conn.query_row("SELECT category FROM categories WHERE key='company-project'",[],|r|r.get::<_,String>(0)).unwrap(),"work");
    assert_eq!(conn.query_row("SELECT count(*) FROM folder_hint_files WHERE revision=1",[],|r|r.get::<_,i64>(0)).unwrap(),4);
    drop(conn);
    collect(&roots,&db).unwrap();
    let conn=store::open(&db).unwrap();
    assert_eq!(conn.query_row("SELECT count(*) FROM folder_hint_files WHERE revision=1",[],|r|r.get::<_,i64>(0)).unwrap(),4);
    let stored:Vec<String>=conn.prepare("SELECT hint FROM folder_hints").unwrap().query_map([],|r|r.get(0)).unwrap().collect::<rusqlite::Result<_>>().unwrap();
    assert!(!stored.iter().any(|v|v.contains("PRIVATE CONTENT") || v.contains("/")));
    conn.execute_batch("PRAGMA wal_checkpoint(FULL)").unwrap();
    let bytes=fs::read(&db).unwrap();
    let text=String::from_utf8_lossy(&bytes);
    assert!(!text.contains("PRIVATE CONTENT"));
    assert!(!text.contains(&projects[1].1.to_string_lossy().to_string()));
}

#[test]
fn stale_rule_evidence_and_ambiguous_paths_do_not_create_guesses() {
    let tmp=TempDir::new().unwrap();
    let mut conn=store::open(&tmp.path().join("db.sqlite")).unwrap();
    conn.execute("INSERT INTO events VALUES ('x','codex','structured','t','u',1,'m','','same',1,0,0,0,0,0,1)",[]).unwrap();
    let work=tmp.path().join("company");let personal=tmp.path().join("private");
    let r1=folder_rules::save(&mut conn,&[FolderRule{path:work.to_string_lossy().into(),category:"work".into()}]).unwrap();
    conn.execute("INSERT INTO folder_hints VALUES (?1,'codex','same','work')",[r1.revision]).unwrap();
    assert_eq!(suggestions::list(&conn).unwrap()[0].choice.category,"work");
    let r2=folder_rules::save(&mut conn,&[FolderRule{path:personal.to_string_lossy().into(),category:"personal".into()}]).unwrap();
    assert!(suggestions::list(&conn).unwrap().is_empty()); // an old in-flight scan cannot apply stale rules
    conn.execute("INSERT INTO folder_hints VALUES (?1,'codex','same','personal')",[r2.revision]).unwrap();
    conn.execute("INSERT INTO folder_hints VALUES (?1,'codex','same','unmatched')",[r2.revision]).unwrap();
    assert!(suggestions::list(&conn).unwrap().is_empty()); // same name occurs in and outside the configured folder
    let invalid = [FolderRule {path:"/".into(),category:"work".into()}];
    assert!(folder_rules::save(&mut conn,&invalid).is_err());
    assert_eq!(folder_rules::load(&conn).unwrap().revision,r2.revision);
}

#[test]
fn a_symlink_leaving_a_work_folder_is_not_assumed_to_be_work() {
    use std::os::unix::fs::symlink;
    let tmp=TempDir::new().unwrap();
    let work=tmp.path().join("work");let outside=tmp.path().join("outside");
    fs::create_dir_all(&work).unwrap();fs::create_dir_all(&outside).unwrap();
    symlink(&outside,work.join("shortcut")).unwrap();
    let mut conn=store::open(&tmp.path().join("db.sqlite")).unwrap();
    let rules=folder_rules::save(&mut conn,&[FolderRule {path:work.to_string_lossy().into(),category:"work".into()}]).unwrap();
    assert_eq!(rules.category(&work.join("shortcut").to_string_lossy()),None);
}
