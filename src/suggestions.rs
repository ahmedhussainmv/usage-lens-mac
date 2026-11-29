//! Conservative project-category suggestions from local metadata and user choices.
use crate::{folder_rules, store};
use anyhow::{bail, Result};
use rusqlite::{params, Connection, OptionalExtension};
use serde::{Deserialize, Serialize};
use std::collections::{HashMap, HashSet};

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq, Hash)]
pub struct Choice {
    pub source: String,
    pub project: String,
    pub category: String,
}

#[derive(Clone, Debug, Deserialize, PartialEq, Eq)]
pub struct ReviewChoice {
    pub source: String,
    pub project: String,
    pub suggested: String,
    pub selected: String,
}

#[derive(Clone, Debug, Serialize, PartialEq, Eq)]
pub struct Suggestion {
    #[serde(flatten)]
    pub choice: Choice,
    pub reason: String,
}

fn flag(category: &str) -> u8 {
    match category {
        "work" => 1,
        "personal" => 2,
        "unknown" | "unmatched" => 4,
        _ => 0,
    }
}

fn generic_project(name: &str) -> bool {
    let name = name.trim().to_ascii_lowercase();
    name.len() < 3
        || matches!(
            name.as_str(),
            "unknown project" | "app" | "src" | "code" | "projects" | "computer use"
        )
}

/// Suggest only unassigned projects with non-conflicting metadata. A default
/// category is not treated as a decision made by the user.
pub fn list(conn: &Connection) -> Result<Vec<Suggestion>> {
    let mut assigned = HashMap::new();
    let mut confirmed_by_name: HashMap<(String, String), u8> = HashMap::new();
    let mut stmt =
        conn.prepare("SELECT source,key,category FROM categories WHERE scope='project'")?;
    for row in stmt.query_map([], |r| {
        Ok((
            r.get::<_, String>(0)?,
            r.get::<_, String>(1)?,
            r.get::<_, String>(2)?,
        ))
    })? {
        let (source, project, category) = row?;
        *confirmed_by_name
            .entry((source.clone(), project.to_ascii_lowercase()))
            .or_default() |= flag(&category);
        assigned.insert((source, project), category);
    }
    let mut hints: HashMap<(String, String), u8> = HashMap::new();
    let mut stmt = conn.prepare("SELECT source,project,hint FROM project_hints")?;
    for row in stmt.query_map([], |r| {
        Ok((
            r.get::<_, String>(0)?,
            r.get::<_, String>(1)?,
            r.get::<_, String>(2)?,
        ))
    })? {
        let (source, project, hint) = row?;
        *hints.entry((source, project)).or_default() |= flag(&hint);
    }
    let rules = folder_rules::load(conn)?;
    let mut folder_hints: HashMap<(String, String), u8> = HashMap::new();
    if !rules.rules.is_empty() {
        let mut stmt = conn.prepare("SELECT source,project,hint FROM folder_hints WHERE revision=?1")?;
        for row in stmt.query_map([rules.revision], |r| {
            Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?, r.get::<_, String>(2)?))
        })? {
            let (source, project, hint) = row?;
            *folder_hints.entry((source, project)).or_default() |= flag(&hint);
        }
    }
    let mut stmt =
        conn.prepare("SELECT DISTINCT source,project FROM counted_events ORDER BY project,source")?;
    let rows = stmt.query_map([], |r| Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?)))?;
    let mut out = Vec::new();
    for row in rows {
        let (source, project) = row?;
        if generic_project(&project) || assigned.contains_key(&(source.clone(), project.clone())) {
            continue;
        }
        let key = (source.clone(), project.clone());
        let path = if rules.rules.is_empty() { *hints.get(&key).unwrap_or(&0) }
            else { *folder_hints.get(&key).unwrap_or(&0) };
        let other_source = if source == "codex" { "claude" } else { "codex" };
        let confirmed = *confirmed_by_name
            .get(&(other_source.into(), project.to_ascii_lowercase()))
            .unwrap_or(&0);
        // Mixed or unknown locations and disagreement with an existing decision
        // are ambiguous. Leave them for manual review instead of guessing.
        if (rules.rules.is_empty() && path & 4 != 0)
            || (!rules.rules.is_empty() && path & 4 != 0 && path & 3 != 0)
            || path & 3 == 3
            || confirmed == 3
            || (path & 3 != 0 && confirmed != 0 && path & 3 != confirmed)
        {
            continue;
        }
        let (suggested, reason) = if !rules.rules.is_empty() && (path == 1 || path == 2) {
            (path, "The recorded folder is inside a folder you configured")
        } else if confirmed == 1 || confirmed == 2 {
            (
                confirmed,
                "You assigned the same project name in the other source",
            )
        } else if rules.rules.is_empty() && path == 1 {
            (
                1,
                "A recorded project folder is under a work-related folder",
            )
        } else if rules.rules.is_empty() && path == 2 {
            (
                2,
                "A recorded project folder is under a personal-related folder",
            )
        } else {
            continue;
        };
        out.push(Suggestion {
            choice: Choice {
                source,
                project,
                category: if suggested == 1 { "work" } else { "personal" }.into(),
            },
            reason: reason.into(),
        });
    }
    Ok(out)
}

/// Apply reviewed suggestions together, without overwriting an explicit choice.
pub fn accept(conn: &mut Connection, choices: &[Choice]) -> Result<usize> {
    let reviewed: Vec<_> = choices.iter().map(|c| ReviewChoice {
        source: c.source.clone(), project: c.project.clone(),
        suggested: c.category.clone(), selected: c.category.clone(),
    }).collect();
    review(conn, &reviewed)
}

/// Apply the categories selected in review, including deliberate alternatives.
/// Validate the complete batch against current suggestions before writing anything.
pub fn review(conn: &mut Connection, choices: &[ReviewChoice]) -> Result<usize> {
    let tx = conn.transaction()?;
    let available: HashSet<Choice> = list(&tx)?.into_iter().map(|s| s.choice).collect();
    let mut unique: HashMap<(String, String), ReviewChoice> = HashMap::new();
    for choice in choices {
        if !matches!(choice.source.as_str(), "codex" | "claude")
            || !matches!(choice.suggested.as_str(), "work" | "personal")
            || !matches!(choice.selected.as_str(), "work" | "personal")
        {
            bail!("Invalid project category review.");
        }
        let key = (choice.source.clone(), choice.project.clone());
        if let Some(previous) = unique.insert(key, choice.clone()) {
            if previous != *choice { bail!("A project has conflicting selected categories."); }
            continue;
        }
        let existing: Option<String> = tx
            .query_row(
                "SELECT category FROM categories WHERE scope='project' AND source=?1 AND key=?2",
                params![choice.source, choice.project],
                |r| r.get(0),
            )
            .optional()?;
        if let Some(existing) = existing {
            if existing != choice.selected {
                bail!("A project category changed; refresh suggestions and review again.");
            }
        } else if !available.contains(&Choice { source: choice.source.clone(), project: choice.project.clone(), category: choice.suggested.clone() }) {
            bail!("A project suggestion changed; refresh suggestions and review again.");
        }
    }
    for choice in unique.values() {
        store::set_category(
            &tx,
            "project",
            &choice.source,
            &choice.project,
            &choice.selected,
        )?;
    }
    let count = unique.len();
    tx.commit()?;
    Ok(count)
}
