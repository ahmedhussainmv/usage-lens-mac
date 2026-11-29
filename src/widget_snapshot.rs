//! Small, local-only aggregates shared with the macOS widget extension.
use anyhow::{Context, Result};
use chrono::{Days, Local, Utc};
use rusqlite::Connection;
use serde::Serialize;
use std::{
    collections::HashMap,
    fs::{self, OpenOptions},
    io::Write,
    os::unix::fs::OpenOptionsExt,
    path::Path,
};

#[derive(Debug, Serialize)]
pub struct WidgetDay {
    pub date: String,
    pub tokens: i64,
}

#[derive(Debug, Serialize)]
pub struct WidgetGroup {
    pub name: String,
    pub source: String,
    pub tokens: i64,
}

#[derive(Debug, Serialize)]
pub struct WidgetSnapshot {
    pub version: u8,
    pub updated_at: i64,
    pub tokens: i64,
    pub today_tokens: i64,
    pub today_date: String,
    pub threads: i64,
    pub records: i64,
    pub codex_tokens: i64,
    pub claude_tokens: i64,
    pub cache_read: i64,
    pub work_tokens: i64,
    pub personal_tokens: i64,
    pub estimate: Option<f64>,
    pub estimate_partial: bool,
    pub days: Vec<WidgetDay>,
    pub top_models: Vec<WidgetGroup>,
    pub top_projects: Vec<WidgetGroup>,
}

// Column names come only from the two fixed calls below, never from user input.
fn top_groups(conn: &Connection, column: &str) -> Result<Vec<WidgetGroup>> {
    debug_assert!(matches!(column, "model" | "project"));
    let sql = format!("SELECT e.{column}, e.source, SUM(e.uncached+e.cache_read+e.cache_write+e.output) AS tokens \
        FROM categorized_events_v2 e GROUP BY e.{column}, e.source ORDER BY tokens DESC, e.{column}, e.source LIMIT 3");
    let mut statement = conn.prepare(&sql)?;
    let groups = statement.query_map([], |row| {
        Ok(WidgetGroup { name: row.get(0)?, source: row.get(1)?, tokens: row.get(2)? })
    })?.collect::<rusqlite::Result<Vec<_>>>()?;
    Ok(groups)
}

pub fn build(conn: &Connection) -> Result<WidgetSnapshot> {
    // One read transaction keeps all widget fields consistent while another scan writes.
    // Only run the queries needed by widgets; the full UI report includes more expensive
    // diagnostics and is calculated separately when the window needs it.
    let tx = conn.unchecked_transaction()?;
    let (records, threads, tokens, cache_read, codex_tokens, claude_tokens,
        work_tokens, personal_tokens, unpriced, estimate): (i64, i64, i64, i64, i64, i64, i64, i64, i64, f64) = tx.query_row(
        "SELECT COUNT(*), COUNT(DISTINCT e.source||':'||e.thread),
         COALESCE(SUM(e.uncached+e.cache_read+e.cache_write+e.output),0), COALESCE(SUM(e.cache_read),0),
         COALESCE(SUM(CASE WHEN e.source='codex' THEN e.uncached+e.cache_read+e.cache_write+e.output ELSE 0 END),0),
         COALESCE(SUM(CASE WHEN e.source='claude' THEN e.uncached+e.cache_read+e.cache_write+e.output ELSE 0 END),0),
         COALESCE(SUM(CASE WHEN e.category='work' THEN e.uncached+e.cache_read+e.cache_write+e.output ELSE 0 END),0),
         COALESCE(SUM(CASE WHEN e.category='personal' THEN e.uncached+e.cache_read+e.cache_write+e.output ELSE 0 END),0),
         COALESCE(SUM(CASE WHEN r.model IS NULL THEN 1 ELSE 0 END),0),
         COALESCE(SUM((e.uncached*r.input+e.cache_read*r.cache_read+e.cache_write*r.cache_write+e.output*r.output)/1000000.0),0)
         FROM categorized_events_v2 e LEFT JOIN rates r ON r.model=e.model AND r.source=e.source", [],
        |r| Ok((r.get(0)?,r.get(1)?,r.get(2)?,r.get(3)?,r.get(4)?,r.get(5)?,r.get(6)?,r.get(7)?,r.get(8)?,r.get(9)?)),
    )?;
    let daily: HashMap<String, i64> = {
        let mut statement = tx.prepare("WITH RECURSIVE days(day) AS (
            SELECT date('now','localtime','-13 days')
            UNION ALL SELECT date(day,'+1 day') FROM days WHERE day<date('now','localtime')
            ) SELECT d.day, SUM(e.uncached+e.cache_read+e.cache_write+e.output)
            FROM days d JOIN categorized_events_v2 e
              ON e.ts>=unixepoch(d.day,'utc') AND e.ts<unixepoch(d.day,'+1 day','utc')
            GROUP BY d.day")?;
        let rows = statement.query_map([], |r| Ok((r.get(0)?, r.get(1)?)))?;
        rows.collect::<rusqlite::Result<_>>()?
    };
    let today = Local::now().date_naive();
    let days: Vec<_> = (0..14u64).rev().map(|ago| {
        let date = today.checked_sub_days(Days::new(ago)).unwrap().to_string();
        WidgetDay { tokens: *daily.get(&date).unwrap_or(&0), date }
    }).collect();
    let today_date = today.to_string();
    let today_tokens = *daily.get(&today_date).unwrap_or(&0);
    let top_models = top_groups(&tx, "model")?;
    let top_projects = top_groups(&tx, "project")?;
    tx.commit()?;
    Ok(WidgetSnapshot {
        version: 1, updated_at: Utc::now().timestamp(), tokens, today_tokens, today_date,
        threads, records, codex_tokens, claude_tokens, cache_read, work_tokens, personal_tokens,
        estimate: if records == 0 || unpriced == records { None } else { Some(estimate) },
        estimate_partial: unpriced > 0, days, top_models, top_projects,
    })
}

/// Replace the snapshot atomically; the widget never observes a partially written file.
pub fn write(snapshot: &WidgetSnapshot, dir: &Path) -> Result<()> {
    fs::create_dir_all(dir).context("Cannot open widget data container")?;
    let tmp = dir.join(format!(".usage-{}-{}.tmp", std::process::id(), Utc::now().timestamp_nanos_opt().unwrap_or_default()));
    let result = (|| -> Result<()> {
        let mut f = OpenOptions::new().write(true).create_new(true).mode(0o600).open(&tmp)?;
        serde_json::to_writer(&mut f, snapshot)?;
        f.flush()?;
        fs::rename(&tmp, dir.join("usage-snapshot.json"))?;
        Ok(())
    })();
    if result.is_err() { let _ = fs::remove_file(&tmp); }
    result.context("Cannot update widget summary")
}
