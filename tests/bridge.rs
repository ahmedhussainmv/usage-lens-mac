use serde_json::json;
use tempfile::TempDir;
use usage_lens_mac::{bridge, store};

#[test]
fn swiftui_engine_returns_reports_and_applies_only_reviewed_suggestions() {
    let dir = TempDir::new().unwrap();
    let db = dir.path().join("usage.sqlite");
    let base = json!({"operation":"scan","database":db,"home":"/unused","demo":true});
    bridge::dispatch(&base).unwrap();
    let request =
        json!({"operation":"summary","database":db,"demo":true,"source":"both","category":"all"});
    let before = bridge::dispatch(&request).unwrap();
    assert!(before["events"].as_i64().unwrap() > 100);
    let choices = before["suggestions"].as_array().unwrap();
    assert!(!choices.is_empty());
    let choice = &choices[0];
    let conn = store::open(&db).unwrap();
    let count: i64 = conn
        .query_row(
            "SELECT count(*) FROM categories WHERE scope='project' AND source=?1 AND key=?2",
            rusqlite::params![
                choice["source"].as_str().unwrap(),
                choice["project"].as_str().unwrap()
            ],
            |r| r.get(0),
        )
        .unwrap();
    assert_eq!(count, 0);
    drop(conn);
    let accepted = bridge::dispatch(
        &json!({"operation":"accept_suggestions","database":db,"demo":true,"choices":[choice]}),
    )
    .unwrap();
    assert_eq!(accepted["accepted"], 1);
    let after = bridge::dispatch(&request).unwrap();
    assert_eq!(after["events"], before["events"]);
    assert_eq!(
        after["suggestions"].as_array().unwrap().len() + 1,
        choices.len()
    );
    let report = bridge::dispatch(
        &json!({"operation":"report","database":db,"demo":true,"source":"both","category":"all"}),
    )
    .unwrap();
    assert!(!report.as_array().unwrap().is_empty());
}

#[test]
fn bridge_rejects_invalid_filters_and_does_not_hide_errors() {
    let dir = TempDir::new().unwrap();
    let db = dir.path().join("usage.sqlite");
    let error = bridge::dispatch(
        &json!({"operation":"summary","database":db,"source":"other","category":"all"}),
    )
    .unwrap_err();
    assert!(error.to_string().contains("Invalid report filter"));
}

#[test]
fn appearance_preference_can_load_and_save_without_loading_a_report() {
    let dir = TempDir::new().unwrap();
    let db = dir.path().join("usage.sqlite");
    let request = json!({"operation":"preferences","database":db});
    assert_eq!(bridge::dispatch(&request).unwrap()["appearance"], "auto");
    bridge::dispatch(&json!({"operation":"set_setting","database":db,"key":"appearance","value":"dark"})).unwrap();
    assert_eq!(bridge::dispatch(&request).unwrap()["appearance"], "dark");
    assert!(bridge::dispatch(&json!({"operation":"set_setting","database":db,"key":"appearance","value":"invalid"})).is_err());
    assert_eq!(bridge::dispatch(&request).unwrap()["appearance"], "dark");
}

#[test]
fn bridge_saves_the_category_chosen_in_the_suggestion_dropdown() {
    let dir = TempDir::new().unwrap();
    let db = dir.path().join("usage.sqlite");
    bridge::dispatch(&json!({"operation":"scan","database":db,"home":"/unused","demo":true})).unwrap();
    let report = bridge::dispatch(&json!({"operation":"summary","database":db,"demo":true,"source":"both","category":"all"})).unwrap();
    let item = &report["suggestions"][0];
    let selected = if item["category"] == "work" { "personal" } else { "work" };
    let result = bridge::dispatch(&json!({"operation":"review_suggestions","database":db,"demo":true,"choices":[{
        "source":item["source"],"project":item["project"],"suggested":item["category"],"selected":selected
    }]})).unwrap();
    assert_eq!(result["accepted"], 1);
    let conn = store::open(&db).unwrap();
    let saved: String = conn.query_row("SELECT category FROM categories WHERE scope='project' AND source=?1 AND key=?2", rusqlite::params![item["source"].as_str().unwrap(),item["project"].as_str().unwrap()], |r|r.get(0)).unwrap();
    assert_eq!(saved, selected);
}

#[test]
fn reports_include_projects_beyond_the_old_top_500_limit() {
    let dir = TempDir::new().unwrap();
    let db = dir.path().join("usage.sqlite");
    let mut conn = store::open(&db).unwrap();
    let tx = conn.transaction().unwrap();
    for i in 0..510 {
        let name = format!("project-{i:04}");
        tx.execute("INSERT INTO events VALUES (?1,'codex','structured',?1,?1,1,'model','',?1,1,0,0,0,0,0,1)", [&name]).unwrap();
    }
    tx.commit().unwrap();
    drop(conn);
    let report = bridge::dispatch(
        &json!({"operation":"summary","database":db,"source":"both","category":"all"}),
    )
    .unwrap();
    assert_eq!(report["projects"].as_array().unwrap().len(), 510);
    assert!(report["projects"]
        .as_array()
        .unwrap()
        .iter()
        .any(|p| p["label"] == "project-0509"));
}

#[test]
fn category_review_refreshes_the_local_widget_summary() {
    use std::{fs, io::Write};
    let dir = TempDir::new().unwrap();
    let home = dir.path().join("home");
    let sessions = home.join(".codex/sessions");
    fs::create_dir_all(&sessions).unwrap();
    let mut f = fs::File::create(sessions.join("session.jsonl")).unwrap();
    writeln!(
        f,
        "{}",
        json!({"type":"session_meta","payload":{"id":"a","cwd":"/work/example"}})
    )
    .unwrap();
    writeln!(
        f,
        "{}",
        json!({"type":"turn_context","payload":{"turn_id":"b","model":"m"}})
    )
    .unwrap();
    writeln!(f, "{}", json!({"type":"token_usage_record","payload":{"turn_id":"b","response_id":"c","usage":{"input_tokens":2,"output_tokens":1}}})).unwrap();
    drop(f);
    let db = dir.path().join("usage.sqlite");
    let widget = dir.path().join("widget");
    let conn = store::open(&db).unwrap();
    store::set_default_category(&conn, "personal").unwrap();
    drop(conn);
    bridge::dispatch(&json!({"operation":"scan","database":db,"home":home,"widget_dir":widget}))
        .unwrap();
    let before: serde_json::Value =
        serde_json::from_slice(&fs::read(widget.join("usage-snapshot.json")).unwrap()).unwrap();
    assert_eq!(before["personal_tokens"], 3);
    let summary = bridge::dispatch(
        &json!({"operation":"summary","database":db,"source":"both","category":"all"}),
    )
    .unwrap();
    let suggestion = &summary["suggestions"][0];
    bridge::dispatch(&json!({"operation":"accept_suggestions","database":db,"widget_dir":widget,"choices":[suggestion]})).unwrap();
    let after: serde_json::Value =
        serde_json::from_slice(&fs::read(widget.join("usage-snapshot.json")).unwrap()).unwrap();
    assert_eq!(after["work_tokens"], 3);
    assert_eq!(after["personal_tokens"], 0);
}
