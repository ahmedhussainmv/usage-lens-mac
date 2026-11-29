use chrono::Utc;
use tempfile::TempDir;
use usage_lens_mac::{store, widget_snapshot};

#[test]
fn snapshot_uses_counted_events_and_contains_no_conversation_text() {
    let tmp = TempDir::new().unwrap();
    let conn = store::open(&tmp.path().join("usage.sqlite")).unwrap();
    let now = Utc::now().timestamp();
    let insert = "INSERT INTO events VALUES (?1,?2,?3,?4,?5,?6,?7,?8,?9,?10,?11,?12,?13,?14,0,1)";
    conn.execute(insert, rusqlite::params!["one", "codex", "structured", "private-thread", "private-turn", now, "model-a", "high", "project-a", 10, 20, 0, 5, 2]).unwrap();
    // An overlapping legacy record is excluded by the same accounting view as the app.
    conn.execute(insert, rusqlite::params!["two", "codex", "legacy", "private-thread", "private-turn", now, "model-a", "high", "project-a", 10, 20, 0, 5, 2]).unwrap();
    conn.execute(insert, rusqlite::params!["three", "claude", "assistant", "private-thread-2", "private-turn-2", now, "model-b", "low", "project-b", 2, 3, 4, 1, 0]).unwrap();
    store::set_category(&conn, "project", "claude", "project-b", "personal").unwrap();
    let snapshot = widget_snapshot::build(&conn).unwrap();
    assert_eq!((snapshot.tokens, snapshot.codex_tokens, snapshot.claude_tokens), (45, 35, 10));
    assert_eq!((snapshot.work_tokens, snapshot.personal_tokens), (35, 10));
    assert_eq!((snapshot.records, snapshot.today_tokens), (2, 45));
    assert!(snapshot.estimate.is_none());
    widget_snapshot::write(&snapshot, tmp.path()).unwrap();
    let json = std::fs::read_to_string(tmp.path().join("usage-snapshot.json")).unwrap();
    assert!(!json.contains("private-thread"));
    assert!(!json.contains("private-turn"));
    assert_eq!(serde_json::from_str::<serde_json::Value>(&json).unwrap()["tokens"], 45);
}
