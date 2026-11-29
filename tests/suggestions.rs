use serde_json::json;
use std::{fs, io::Write};
use tempfile::TempDir;
use usage_lens_mac::{
    collector::{collect, Roots},
    store,
    suggestions::{self, Choice, ReviewChoice},
};

fn event(conn: &rusqlite::Connection, source: &str, project: &str) {
    conn.execute(
        "INSERT INTO events VALUES (?1,?2,'structured',?1,?1,1,'model','',?3,1,0,0,0,0,0,1)",
        rusqlite::params![format!("{source}:{project}"), source, project],
    )
    .unwrap();
}

#[test]
fn review_applies_both_suggested_and_user_selected_categories_atomically() {
    let tmp = TempDir::new().unwrap();
    let mut conn = store::open(&tmp.path().join("db.sqlite")).unwrap();
    for name in ["alpha", "beta"] {
        event(&conn, "codex", name);
        conn.execute("INSERT INTO project_hints VALUES ('codex',?1,'work')", [name]).unwrap();
    }
    let choices = vec![
        ReviewChoice { source:"codex".into(), project:"alpha".into(), suggested:"work".into(), selected:"work".into() },
        ReviewChoice { source:"codex".into(), project:"beta".into(), suggested:"work".into(), selected:"personal".into() },
    ];
    assert_eq!(suggestions::review(&mut conn, &choices).unwrap(), 2);
    assert_eq!(suggestions::review(&mut conn, &choices).unwrap(), 2); // safe to retry
    let assigned = |project: &str| -> String { conn.query_row("SELECT category FROM categories WHERE scope='project' AND source='codex' AND key=?1", [project], |r| r.get(0)).unwrap() };
    assert_eq!(assigned("alpha"), "work");
    assert_eq!(assigned("beta"), "personal");
}

#[test]
fn changed_suggestion_rejects_an_entire_mixed_review() {
    let tmp = TempDir::new().unwrap();
    let mut conn = store::open(&tmp.path().join("db.sqlite")).unwrap();
    for name in ["alpha", "beta"] {
        event(&conn, "codex", name);
        conn.execute("INSERT INTO project_hints VALUES ('codex',?1,'work')", [name]).unwrap();
    }
    let choices = vec![
        ReviewChoice { source:"codex".into(), project:"alpha".into(), suggested:"work".into(), selected:"personal".into() },
        ReviewChoice { source:"codex".into(), project:"beta".into(), suggested:"work".into(), selected:"work".into() },
    ];
    store::set_category(&conn,"project","codex","beta","personal").unwrap();
    assert!(suggestions::review(&mut conn,&choices).is_err());
    let count:i64=conn.query_row("SELECT count(*) FROM categories WHERE key='alpha'",[],|r|r.get(0)).unwrap();
    assert_eq!(count,0);
}

#[test]
fn suggestions_are_reviewable_and_conflicts_are_not_guessed() {
    let tmp = TempDir::new().unwrap();
    let mut conn = store::open(&tmp.path().join("db.sqlite")).unwrap();
    for name in ["alpha", "beta", "mixed", "unknown", "confirmed"] {
        event(&conn, "codex", name);
    }
    event(&conn, "claude", "confirmed");
    for (project, hint) in [
        ("alpha", "work"),
        ("beta", "personal"),
        ("mixed", "work"),
        ("mixed", "personal"),
        ("unknown", "unknown"),
    ] {
        conn.execute(
            "INSERT INTO project_hints VALUES ('codex',?1,?2)",
            rusqlite::params![project, hint],
        )
        .unwrap();
    }
    store::set_category(&conn, "project", "claude", "confirmed", "work").unwrap();
    let proposed = suggestions::list(&conn).unwrap();
    assert_eq!(proposed.len(), 3);
    assert!(proposed
        .iter()
        .any(|s| s.choice.project == "alpha" && s.choice.category == "work"));
    assert!(proposed
        .iter()
        .any(|s| s.choice.project == "beta" && s.choice.category == "personal"));
    assert!(proposed
        .iter()
        .any(|s| s.choice.project == "confirmed" && s.reason.contains("other source")));
    assert_eq!(
        conn.query_row("SELECT COUNT(*) FROM categories", [], |r| r
            .get::<_, i64>(0))
            .unwrap(),
        1
    );
    let choices: Vec<_> = proposed.iter().map(|s| s.choice.clone()).collect();
    assert_eq!(suggestions::accept(&mut conn, &choices).unwrap(), 3);
    assert!(suggestions::list(&conn).unwrap().is_empty());
    assert_eq!(suggestions::accept(&mut conn, &choices).unwrap(), 3); // retry is safe
}

#[test]
fn stale_bulk_review_never_overwrites_a_manual_choice_or_partially_applies() {
    let tmp = TempDir::new().unwrap();
    let mut conn = store::open(&tmp.path().join("db.sqlite")).unwrap();
    for name in ["alpha", "beta"] {
        event(&conn, "codex", name);
        conn.execute(
            "INSERT INTO project_hints VALUES ('codex',?1,'work')",
            [name],
        )
        .unwrap();
    }
    let choices: Vec<Choice> = suggestions::list(&conn)
        .unwrap()
        .into_iter()
        .map(|s| s.choice)
        .collect();
    store::set_category(&conn, "project", "codex", "beta", "personal").unwrap();
    assert!(suggestions::accept(&mut conn, &choices).is_err());
    assert_eq!(
        conn.query_row(
            "SELECT count(*) FROM categories WHERE key='alpha'",
            [],
            |r| r.get::<_, i64>(0)
        )
        .unwrap(),
        0
    );
    assert_eq!(
        conn.query_row(
            "SELECT category FROM categories WHERE key='beta'",
            [],
            |r| r.get::<_, String>(0)
        )
        .unwrap(),
        "personal"
    );
}

#[test]
fn backfills_folder_clues_without_resetting_usage_or_storing_paths_and_content() {
    let tmp = TempDir::new().unwrap();
    let roots = Roots {
        codex: tmp.path().join("codex"),
        archive: tmp.path().join("archive"),
        claude: tmp.path().join("claude"),
    };
    fs::create_dir_all(&roots.codex).unwrap();
    fs::create_dir_all(&roots.claude).unwrap();
    let mut f = fs::File::create(roots.codex.join("session.jsonl")).unwrap();
    writeln!(f,"{}",json!({"type":"session_meta","payload":{"id":"a","cwd":"/secret-home/work/alpha","base_instructions":"PRIVATE PROMPT"}})).unwrap();
    writeln!(
        f,
        "{}",
        json!({"type":"turn_context","payload":{"turn_id":"b","model":"m"}})
    )
    .unwrap();
    writeln!(f,"{}",json!({"type":"token_usage_record","payload":{"turn_id":"b","response_id":"c","usage":{"input_tokens":1,"output_tokens":1}}})).unwrap();
    drop(f);
    let db = tmp.path().join("db.sqlite");
    collect(&roots, &db).unwrap();
    let conn = store::open(&db).unwrap();
    conn.execute("DELETE FROM project_hints", []).unwrap();
    conn.execute("DELETE FROM project_hint_files", []).unwrap();
    drop(conn);
    let scan = collect(&roots, &db).unwrap();
    assert_eq!(scan.bytes_read, 0);
    let conn = store::open(&db).unwrap();
    assert_eq!(suggestions::list(&conn).unwrap()[0].choice.category, "work");
    assert_eq!(
        conn.query_row("SELECT count(*) FROM counted_events", [], |r| r
            .get::<_, i64>(0))
            .unwrap(),
        1
    );
    conn.execute_batch("PRAGMA wal_checkpoint(FULL)").unwrap();
    let bytes = fs::read(&db).unwrap();
    let text = String::from_utf8_lossy(&bytes);
    assert!(!text.contains("PRIVATE PROMPT"));
    assert!(!text.contains("secret-home"));
}

#[test]
fn macos_private_temporary_folder_is_not_assumed_to_be_personal() {
    let tmp = TempDir::new().unwrap();
    let roots = Roots {
        codex: tmp.path().join("codex"),
        archive: tmp.path().join("archive"),
        claude: tmp.path().join("claude"),
    };
    fs::create_dir_all(&roots.codex).unwrap();
    let mut f = fs::File::create(roots.codex.join("session.jsonl")).unwrap();
    writeln!(
        f,
        "{}",
        json!({"type":"session_meta","payload":{"id":"a","cwd":"/private/tmp/example"}})
    )
    .unwrap();
    writeln!(
        f,
        "{}",
        json!({"type":"turn_context","payload":{"turn_id":"b","model":"m"}})
    )
    .unwrap();
    writeln!(f,"{}",json!({"type":"token_usage_record","payload":{"turn_id":"b","response_id":"c","usage":{"input_tokens":1,"output_tokens":1}}})).unwrap();
    drop(f);
    let db = tmp.path().join("db.sqlite");
    collect(&roots, &db).unwrap();
    assert!(suggestions::list(&store::open(&db).unwrap())
        .unwrap()
        .is_empty());
}
