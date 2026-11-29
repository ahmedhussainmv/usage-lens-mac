//! Local folder rules for suggesting project categories; never stores session paths.
use crate::store;
use anyhow::{bail, Result};
use rusqlite::{params, Connection};
use serde::{Deserialize, Serialize};
use std::{collections::BTreeMap, fs, path::{Component, Path, PathBuf}};

#[derive(Clone, Debug, Deserialize, Serialize, PartialEq, Eq)]
pub struct FolderRule {
    pub path: String,
    pub category: String,
}

#[derive(Clone, Debug)]
pub struct FolderRules {
    pub revision: i64,
    pub rules: Vec<FolderRule>,
}

fn normalize(path: &Path) -> Option<PathBuf> {
    if !path.is_absolute() { return None; }
    let mut out = PathBuf::from("/");
    for component in path.components() {
        match component {
            Component::RootDir | Component::CurDir => {},
            Component::Normal(part) => out.push(part),
            Component::ParentDir => { if !out.pop() { return None; } },
            Component::Prefix(_) => return None,
        }
    }
    Some(out)
}

impl FolderRules {
    /// The most specific matching folder wins. Unmatched paths remain unknown.
    pub fn category(&self, cwd: &str) -> Option<String> {
        let path = normalize(Path::new(cwd))?;
        // Resolve existing symlinks so a shortcut inside a Work folder that
        // points outside it is not silently classified as Work.
        let resolved = fs::canonicalize(&path).ok().and_then(|p| normalize(&p));
        let actual = resolved.as_ref().unwrap_or(&path);
        self.rules.iter().filter_map(|rule| {
            let root = Path::new(&rule.path);
            if actual.starts_with(root) {
                Some((root.components().count(), rule.category.clone()))
            } else { None }
        }).max_by_key(|(depth, _)| *depth).map(|(_, category)| category)
    }
}

pub fn load(conn: &Connection) -> Result<FolderRules> {
    let revision = store::setting(conn, "folder_rules_revision")?
        .and_then(|s| s.parse().ok()).unwrap_or(0);
    let mut stmt = conn.prepare("SELECT path,category FROM folder_rules ORDER BY path")?;
    let rules = stmt.query_map([], |r| Ok(FolderRule { path: r.get(0)?, category: r.get(1)? }))?
        .collect::<rusqlite::Result<_>>()?;
    Ok(FolderRules { revision, rules })
}

/// Replace folder rules atomically. Incrementing the revision invalidates only
/// derived folder evidence, never events or explicitly saved project choices.
pub fn save(conn: &mut Connection, input: &[FolderRule]) -> Result<FolderRules> {
    let mut normalized = BTreeMap::new();
    for rule in input {
        if !matches!(rule.category.as_str(), "work" | "personal") { bail!("Choose Work or Personal for each folder."); }
        let path = normalize(Path::new(&rule.path)).filter(|p| p != Path::new("/"))
            .ok_or_else(|| anyhow::anyhow!("Choose an absolute folder below the root of the disk."))?;
        let path = fs::canonicalize(&path).ok().and_then(|p| normalize(&p)).unwrap_or(path);
        let text = path.to_str().ok_or_else(|| anyhow::anyhow!("The folder path is not valid Unicode."))?.to_owned();
        if let Some(previous) = normalized.insert(text, rule.category.clone()) {
            if previous != rule.category { bail!("A folder cannot be both Work and Personal."); }
        }
    }
    let proposed: Vec<FolderRule> = normalized.into_iter().map(|(path,category)| FolderRule { path, category }).collect();
    let tx = conn.transaction()?;
    let existing = load(&tx)?;
    if existing.rules == proposed { tx.commit()?; return Ok(existing); }
    let revision = existing.revision.checked_add(1).ok_or_else(|| anyhow::anyhow!("Folder rule revision overflow."))?;
    tx.execute("DELETE FROM folder_rules", [])?;
    for rule in &proposed {
        tx.execute("INSERT INTO folder_rules(path,category) VALUES (?1,?2)", params![rule.path,rule.category])?;
    }
    store::set_setting(&tx, "folder_rules_revision", &revision.to_string())?;
    // Old in-flight scans may still write their own revision; readers only use
    // the current revision, so old evidence cannot affect new classifications.
    tx.execute("DELETE FROM folder_hints WHERE revision < ?1", [revision.saturating_sub(1)])?;
    tx.execute("DELETE FROM folder_hint_files WHERE revision < ?1", [revision.saturating_sub(1)])?;
    tx.commit()?;
    Ok(FolderRules { revision, rules: proposed })
}
