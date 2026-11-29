//! JSON boundary between the SwiftUI interface and the local Rust engine.
use crate::{
    collector, demo, folder_rules, pricing,
    store::{self, Filter, Group, Rate},
    suggestions, update, widget_snapshot,
};
use anyhow::{bail, Context, Result};
use serde_json::{json, Value};
use std::{
    ffi::{CStr, CString},
    os::raw::c_char,
    path::{Path, PathBuf},
};

fn text<'a>(v: &'a Value, key: &str) -> Result<&'a str> {
    v.get(key)
        .and_then(Value::as_str)
        .with_context(|| format!("Missing {key}"))
}
fn filter(v: &Value) -> Result<Filter> {
    let source = v.get("source").and_then(Value::as_str).unwrap_or("both");
    let category = v.get("category").and_then(Value::as_str).unwrap_or("all");
    if !matches!(source, "both" | "codex" | "claude")
        || !matches!(category, "all" | "work" | "personal")
    {
        bail!("Invalid report filter.");
    }
    Ok(Filter {
        source: source.into(),
        category: category.into(),
        since: v.get("since").and_then(Value::as_i64),
    })
}
fn group(g: &Group) -> Value {
    json!({"label":g.label,"source":g.source,"effort":g.effort,"events":g.events,
        "uncached":g.uncached,"cache_read":g.cache_read,"cache_write":g.cache_write,"output":g.output})
}
fn widget(conn: &rusqlite::Connection, request: &Value) -> bool {
    if request
        .get("demo")
        .and_then(Value::as_bool)
        .unwrap_or(false)
    {
        return true;
    }
    let Some(dir) = request.get("widget_dir").and_then(Value::as_str) else {
        return false;
    };
    widget_snapshot::build(conn)
        .and_then(|s| widget_snapshot::write(&s, Path::new(dir)))
        .is_ok()
}

pub fn dispatch(request: &Value) -> Result<Value> {
    let db = PathBuf::from(text(request, "database")?);
    let demo_mode = request
        .get("demo")
        .and_then(Value::as_bool)
        .unwrap_or(false);
    match text(request, "operation")? {
        "scan" => {
            if demo_mode && !db.exists() {
                demo::seed(&db)?;
            }
            let scan = if demo_mode {
                collector::Scan::default()
            } else {
                collector::collect(
                    &collector::Roots::for_home(Path::new(text(request, "home")?)),
                    &db,
                )?
            };
            let conn = store::open(&db)?;
            let pricing_ok = pricing::apply_bundled(&conn).is_ok();
            let widget_ok = widget(&conn, request);
            Ok(json!({"scan":scan,"pricing_ok":pricing_ok,"widget_ok":widget_ok}))
        }
        "preferences" => {
            if demo_mode && !db.exists() {
                demo::seed(&db)?;
            }
            let conn = store::open(&db)?;
            Ok(json!({"appearance":store::setting(&conn,"appearance")?.unwrap_or_else(||"auto".into()),
                "folder_rules":folder_rules::load(&conn)?.rules}))
        }
        "set_folder_rules" => {
            let rules: Vec<folder_rules::FolderRule> = serde_json::from_value(
                request.get("rules").cloned().context("Missing folder rules")?,
            )?;
            let mut conn = store::open(&db)?;
            let result = folder_rules::save(&mut conn, &rules)?;
            Ok(json!({"folder_rules":result.rules,"revision":result.revision}))
        }
        "summary" => {
            if demo_mode && !db.exists() {
                demo::seed(&db)?;
            }
            let conn = store::open(&db)?;
            let summary = store::query(&conn, &filter(request)?)?;
            let projects: Vec<_> = summary
                .projects
                .iter()
                .map(|p| {
                    let explicit = summary
                        .project_cats
                        .get(&(p.source.clone(), p.label.clone()));
                    let mut v = group(p);
                    v["category"] = json!(explicit.unwrap_or(&summary.default_category));
                    v["explicit"] = json!(explicit.is_some());
                    v
                })
                .collect();
            let rates = store::rates(&conn)?;
            let managed = store::managed_rate_keys(&conn)?;
            let rates: Vec<_> = rates
                .iter()
                .map(|r| {
                    json!({"source":r.source,"model":r.model,"input":r.input,
                "cache_read":r.cache_read,"cache_write":r.cache_write,"output":r.output,
                "managed":managed.contains(&(r.source.clone(),r.model.clone()))})
                })
                .collect();
            Ok(
                json!({"events":summary.events,"threads":summary.threads,"uncached":summary.uncached,
                "cache_read":summary.cache_read,"cache_write":summary.cache_write,"output":summary.output,
                "reasoning":summary.reasoning,"incomplete":summary.incomplete,"undated":summary.undated,
                "unpriced":summary.unpriced,"excluded":summary.excluded,"conflicting_turns":summary.conflicting_turns,
                "estimate":summary.estimate,"source_totals":summary.source_totals,
                "models":summary.models.iter().map(group).collect::<Vec<_>>(),"projects":projects,
                "efforts":summary.efforts.iter().map(group).collect::<Vec<_>>(),
                "days":summary.days.iter().map(|d|json!({"date":d.date,"tokens":d.tokens})).collect::<Vec<_>>(),
                "split":summary.split.iter().map(|s|json!({"category":s.category,"tokens":s.tokens,"events":s.events,
                    "threads":s.threads,"estimate":s.estimate,"unpriced":s.unpriced})).collect::<Vec<_>>(),
                "default_category":summary.default_category,"onboarded":summary.onboarded,
                "suggestions":suggestions::list(&conn)?,"rates":rates,
                "appearance":store::setting(&conn,"appearance")?.unwrap_or_else(||"auto".into()),
                "auto_update":store::setting(&conn,"auto_update")?.is_some_and(|s|s=="1")}),
            )
        }
        "assign" => {
            let conn = store::open(&db)?;
            let source = text(request, "source")?;
            let project = text(request, "project")?;
            if text(request, "category")? == "default" {
                store::clear_category(&conn, "project", source, project)?;
            } else {
                store::set_category(
                    &conn,
                    "project",
                    source,
                    project,
                    text(request, "category")?,
                )?;
            }
            Ok(json!({"widget_ok":widget(&conn,request)}))
        }
        "accept_suggestions" => {
            let choices: Vec<suggestions::Choice> = serde_json::from_value(
                request.get("choices").cloned().context("Missing choices")?,
            )?;
            let mut conn = store::open(&db)?;
            let count = suggestions::accept(&mut conn, &choices)?;
            Ok(json!({"accepted":count,"widget_ok":widget(&conn,request)}))
        }
        "review_suggestions" => {
            let choices: Vec<suggestions::ReviewChoice> = serde_json::from_value(
                request.get("choices").cloned().context("Missing choices")?,
            )?;
            let mut conn = store::open(&db)?;
            let count = suggestions::review(&mut conn, &choices)?;
            Ok(json!({"accepted":count,"widget_ok":widget(&conn,request)}))
        }
        "set_default" => {
            let conn = store::open(&db)?;
            store::set_default_category(&conn, text(request, "category")?)?;
            store::set_setting(&conn, "onboarded", "1")?;
            Ok(json!({"widget_ok":widget(&conn,request)}))
        }
        "set_setting" => {
            let key = text(request, "key")?;
            let value = text(request, "value")?;
            if !matches!(
                (key, value),
                ("auto_update", "0" | "1") | ("appearance", "auto" | "light" | "dark")
            ) {
                bail!("Unknown setting.");
            }
            let conn = store::open(&db)?;
            store::set_setting(&conn, key, value)?;
            Ok(json!({}))
        }
        "save_rate" => {
            let number = |key: &str| {
                request
                    .get(key)
                    .and_then(Value::as_f64)
                    .with_context(|| format!("Invalid {key}"))
            };
            let rate = Rate {
                source: text(request, "source")?.into(),
                model: text(request, "model")?.into(),
                input: number("input")?,
                cache_read: number("cache_read")?,
                cache_write: number("cache_write")?,
                output: number("output")?,
            };
            let conn = store::open(&db)?;
            store::save_rate(&conn, &rate)?;
            Ok(json!({"widget_ok":widget(&conn,request)}))
        }
        "refresh_rates" => {
            let catalog = pricing::fetch()?;
            let conn = store::open(&db)?;
            let applied = pricing::apply(&conn, &catalog, chrono::Utc::now().timestamp())?;
            Ok(
                json!({"added":applied.added,"updated":applied.updated,"custom_preserved":applied.custom_preserved,
                "newer_already_installed":applied.newer_already_installed,"widget_ok":widget(&conn,request)}),
            )
        }
        "report" => {
            let conn = store::open(&db)?;
            Ok(json!(store::report_rows(&conn,&filter(request)?)?.iter().map(|r|json!({"category":r.category,
                "source":r.source,"project":r.project,"model":r.model,"events":r.events,"uncached":r.uncached,
                "cache_read":r.cache_read,"cache_write":r.cache_write,"output":r.output,"estimate":r.estimate})).collect::<Vec<_>>()))
        }
        "check_update" => {
            let release = update::check()?;
            Ok(match release {
                Some(r) => json!({"version":r.version,"url":r.url,"notes":r.notes}),
                None => Value::Null,
            })
        }
        _ => bail!("Unknown operation."),
    }
}

/// The caller owns the returned UTF-8 JSON and must release it with `usage_lens_free`.
#[no_mangle]
pub unsafe extern "C" fn usage_lens_call(input: *const c_char) -> *mut c_char {
    let result = std::panic::catch_unwind(|| -> Result<Value> {
        if input.is_null() {
            bail!("Missing request.");
        }
        let request: Value = serde_json::from_str(CStr::from_ptr(input).to_str()?)?;
        dispatch(&request)
    });
    let reply = match result {
        Ok(Ok(value)) => json!({"ok":true,"data":value}),
        Ok(Err(error)) => json!({"ok":false,"error":format!("{error:#}")}),
        Err(_) => json!({"ok":false,"error":"The local operation failed unexpectedly."}),
    };
    CString::new(reply.to_string())
        .expect("JSON has no unescaped NUL")
        .into_raw()
}

#[no_mangle]
pub unsafe extern "C" fn usage_lens_free(value: *mut c_char) {
    if !value.is_null() {
        drop(CString::from_raw(value));
    }
}
