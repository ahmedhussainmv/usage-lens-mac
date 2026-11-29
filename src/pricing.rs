//! Optional, local API-equivalent rate defaults. No usage data leaves the Mac.
use anyhow::{bail, Context, Result};
use chrono::{DateTime, NaiveDate, Utc};
use rusqlite::{params, Connection, OptionalExtension};
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::{collections::HashSet, process::Command};

const BUNDLED: &str = include_str!("../assets/rates.json");
const MAX_CATALOG_BYTES: usize = 262_144;
// These public model IDs are fixed for every user. Never derive network requests
// from a person's local history or project names.
const OPENAI_MODELS: &[&str] = &[
    "gpt-6.2-astra",
    "gpt-6.2-sol",
    "gpt-6-astra",
    "gpt-6-sol",
    "gpt-6.1-sol",
    "gpt-6.1-terra",
    "gpt-6-luna",
    "gpt-5.6-sol",
    "gpt-5.6-terra",
    "gpt-5.6-luna",
];
const CLAUDE_MODELS: &[(&str, &str)] = &[
    ("claude-fable-5-2", "Claude Fable 5.2"),
    ("claude-fable-5-1", "Claude Fable 5.1"),
    ("claude-fable-5", "Claude Fable 5"),
    ("claude-mythos-5-2", "Claude Mythos 5.2"),
    ("claude-mythos-5-1", "Claude Mythos 5.1"),
    ("claude-mythos-5", "Claude Mythos 5"),
    ("claude-opus-5-5", "Claude Opus 5.5"),
    ("claude-opus-5", "Claude Opus 5"),
    ("claude-opus-4-8", "Claude Opus 4.8"),
    ("claude-opus-4-7", "Claude Opus 4.7"),
    ("claude-opus-4-6", "Claude Opus 4.6"),
    ("claude-opus-4-5", "Claude Opus 4.5"),
    ("claude-opus-4-5-20251101", "Claude Opus 4.5"),
    ("claude-sonnet-5-5", "Claude Sonnet 5.5"),
    ("claude-sonnet-5", "Claude Sonnet 5"),
    ("claude-sonnet-4-6", "Claude Sonnet 4.6"),
    ("claude-sonnet-4-5", "Claude Sonnet 4.5"),
    ("claude-sonnet-4-5-20250929", "Claude Sonnet 4.5"),
    ("claude-haiku-4-5", "Claude Haiku 4.5"),
    ("claude-haiku-4-5-20251001", "Claude Haiku 4.5"),
    (
        "claude-haiku-5-5",
        "Claude Haiku 5.5 (for prompts up to 100,000 tokens)",
    ),
];

#[derive(Clone, Debug, Deserialize, Serialize)]
pub struct CatalogRate {
    pub source: String,
    pub model: String,
    pub input: f64,
    pub cache_read: f64,
    pub cache_write: f64,
    pub output: f64,
    #[serde(default)]
    pub expires_at: Option<String>,
}
#[derive(Clone, Debug, Deserialize, Serialize)]
pub struct Catalog {
    pub schema: u32,
    pub revision: u64,
    pub as_of: String,
    pub rates: Vec<CatalogRate>,
}
#[derive(Debug, Default, PartialEq, Eq)]
pub struct Applied {
    pub added: usize,
    pub updated: usize,
    pub expired: usize,
    pub custom_preserved: usize,
    pub newer_already_installed: bool,
}

pub fn parse(text: &str) -> Result<Catalog> {
    if text.len() > MAX_CATALOG_BYTES {
        bail!("Rate catalog is too large.");
    }
    let c: Catalog = serde_json::from_str(text).context("Rate catalog is unreadable")?;
    if c.schema != 1
        || c.revision == 0
        || c.revision > i64::MAX as u64
        || NaiveDate::parse_from_str(&c.as_of, "%Y-%m-%d").is_err()
        || c.rates.is_empty()
        || c.rates.len() > 500
    {
        bail!("Rate catalog has an unsupported format.");
    }
    let mut seen = HashSet::new();
    for r in &c.rates {
        if !matches!(r.source.as_str(), "codex" | "claude")
            || r.model.is_empty()
            || r.model.len() > 128
            || !r
                .model
                .bytes()
                .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'.' | b'-' | b'_'))
            || [r.input, r.cache_read, r.cache_write, r.output]
                .iter()
                .any(|v| !v.is_finite() || *v < 0.0 || *v > 100_000.0)
            || r.expires_at
                .as_ref()
                .is_some_and(|s| DateTime::parse_from_rfc3339(s).is_err())
            || !seen.insert((r.source.as_str(), r.model.as_str()))
        {
            bail!("Rate catalog contains an invalid or duplicate model.");
        }
    }
    Ok(c)
}

fn fingerprint(c: &Catalog) -> Result<String> {
    Ok(format!("{:x}", Sha256::digest(serde_json::to_vec(c)?)))
}

/// Update only catalog-owned rates; existing and manually saved rates remain untouched.
pub fn apply(conn: &Connection, c: &Catalog, now: i64) -> Result<Applied> {
    // Validate even when called directly, before beginning any database changes.
    let c = parse(&serde_json::to_string(c)?)?;
    let fingerprint = fingerprint(&c)?;
    let tx = conn.unchecked_transaction()?;
    let mut result = Applied::default();
    let expired: Vec<(String, String)> = {
        let mut stmt = tx.prepare("SELECT source,model FROM managed_rates WHERE expires_at IS NOT NULL AND expires_at<=?1")?;
        let rows = stmt.query_map([now], |r| Ok((r.get(0)?, r.get(1)?)))?;
        rows.collect::<rusqlite::Result<_>>()?
    };
    for (source, model) in expired {
        tx.execute(
            "DELETE FROM rates WHERE source=?1 AND model=?2",
            params![source, model],
        )?;
        result.expired += tx.execute(
            "DELETE FROM managed_rates WHERE source=?1 AND model=?2",
            params![source, model],
        )?;
    }
    let stored: Option<String> = tx
        .query_row(
            "SELECT value FROM settings WHERE key='pricing_revision'",
            [],
            |r| r.get(0),
        )
        .optional()?;
    let stored = stored.and_then(|s| s.parse::<u64>().ok()).unwrap_or(0);
    if c.revision < stored {
        result.newer_already_installed = true;
        tx.commit()?;
        return Ok(result);
    }
    if c.revision == stored && stored != 0 {
        let saved: Option<String> = tx
            .query_row(
                "SELECT value FROM settings WHERE key='pricing_fingerprint'",
                [],
                |r| r.get(0),
            )
            .optional()?;
        if saved.as_deref() != Some(&fingerprint) {
            bail!("Rate catalog changed without a new revision.");
        }
        tx.commit()?;
        return Ok(result);
    }
    let mut active = HashSet::new();
    for r in &c.rates {
        let expires_at = r
            .expires_at
            .as_ref()
            .map(|s| DateTime::parse_from_rfc3339(s).unwrap().timestamp());
        if expires_at.is_some_and(|t| t <= now) {
            continue;
        }
        active.insert((r.source.clone(), r.model.clone()));
        let managed: bool = tx.query_row(
            "SELECT EXISTS(SELECT 1 FROM managed_rates WHERE source=?1 AND model=?2)",
            params![r.source, r.model],
            |row| row.get(0),
        )?;
        let exists: bool = tx.query_row(
            "SELECT EXISTS(SELECT 1 FROM rates WHERE source=?1 AND model=?2)",
            params![r.source, r.model],
            |row| row.get(0),
        )?;
        if exists && !managed {
            result.custom_preserved += 1;
            continue;
        }
        if managed {
            tx.execute("UPDATE rates SET input=?3,cache_read=?4,cache_write=?5,output=?6 WHERE source=?1 AND model=?2",params![r.source,r.model,r.input,r.cache_read,r.cache_write,r.output])?;
            result.updated += 1;
        } else {
            tx.execute(
                "INSERT INTO rates VALUES (?1,?2,?3,?4,?5,?6)",
                params![
                    r.source,
                    r.model,
                    r.input,
                    r.cache_read,
                    r.cache_write,
                    r.output
                ],
            )?;
            result.added += 1;
        }
        tx.execute("INSERT INTO managed_rates VALUES (?1,?2,?3,?4) ON CONFLICT(source,model) DO UPDATE SET revision=excluded.revision,expires_at=excluded.expires_at",params![r.source,r.model,c.revision as i64,expires_at])?;
    }
    // A later full catalog may withdraw a default whose price is no longer verifiable.
    let managed: Vec<(String, String)> = {
        let mut stmt = tx.prepare("SELECT source,model FROM managed_rates")?;
        let rows = stmt.query_map([], |r| Ok((r.get(0)?, r.get(1)?)))?;
        rows.collect::<rusqlite::Result<_>>()?
    };
    for (source, model) in managed {
        if !active.contains(&(source.clone(), model.clone())) {
            tx.execute(
                "DELETE FROM rates WHERE source=?1 AND model=?2",
                params![source, model],
            )?;
            tx.execute(
                "DELETE FROM managed_rates WHERE source=?1 AND model=?2",
                params![source, model],
            )?;
        }
    }
    for (key, value) in [
        ("pricing_revision", c.revision.to_string()),
        ("pricing_as_of", c.as_of),
        ("pricing_fingerprint", fingerprint),
    ] {
        tx.execute("INSERT INTO settings VALUES (?1,?2) ON CONFLICT(key) DO UPDATE SET value=excluded.value", params![key,value])?;
    }
    tx.commit()?;
    Ok(result)
}

pub fn apply_bundled(conn: &Connection) -> Result<Applied> {
    apply(conn, &parse(BUNDLED)?, Utc::now().timestamp())
}

fn get_page(url: &str) -> Result<String> {
    let output = Command::new("/usr/bin/curl")
        .args([
            "--disable",
            "--fail",
            "--silent",
            "--show-error",
            "--location",
            "--proto",
            "=https",
            "--proto-redir",
            "=https",
            "--max-time",
            "15",
            "--max-filesize",
            "262144",
            "--user-agent",
            concat!("UsageLens/", env!("CARGO_PKG_VERSION")),
            url,
        ])
        .output()
        .context("Could not start the rate update")?;
    if !output.status.success() {
        bail!("Could not download provider pricing.");
    }
    if output.stdout.len() > MAX_CATALOG_BYTES {
        bail!("Provider pricing page is too large.");
    }
    String::from_utf8(output.stdout).context("Provider pricing is not UTF-8")
}

fn dollars(cell: &str) -> Result<f64> {
    let value = cell
        .trim()
        .strip_prefix('$')
        .context("Missing price")?
        .chars()
        .take_while(|c| c.is_ascii_digit() || *c == '.')
        .collect::<String>();
    let number: f64 = value.parse().context("Invalid price")?;
    if !number.is_finite() || number < 0.0 || number > 100_000.0 {
        bail!("Invalid price");
    }
    Ok(number)
}

fn openai_rate(model: &str, markdown: &str) -> Result<CatalogRate> {
    if !markdown.contains(&format!("Model ID: `{model}`")) {
        bail!("Unexpected model page");
    }
    let pricing = markdown
        .split_once("## Pricing")
        .context("Pricing section missing")?
        .1
        .split("\n## ")
        .next()
        .unwrap_or("");
    let mut input = None;
    let mut cached = None;
    let mut output = None;
    let mut write = None;
    for line in pricing.lines().filter(|l| l.starts_with('|')) {
        let cells: Vec<_> = line.split('|').map(str::trim).collect();
        if cells.len() < 4 || cells[3] != "1M tokens" {
            continue;
        }
        let value = match cells[1] {
            "Input" => &mut input,
            "Cached input" => &mut cached,
            "Cache writes" => &mut write,
            "Output" => &mut output,
            _ => continue,
        };
        if value.is_some() {
            bail!("Ambiguous provider price");
        }
        *value = Some(dollars(cells[2])?);
    }
    let input = input.context("Input price missing")?;
    let write = match write {
        Some(v) => v,
        None if pricing
            .contains("Cache writes are billed at 1.25x the uncached input token rate") =>
        {
            input * 1.25
        }
        None => bail!("Cache-write price missing"),
    };
    let mut expires_at = None;
    if pricing.to_ascii_lowercase().contains("promotional pricing") {
        let part = pricing
            .split_once("promotional pricing is available until ")
            .context("Promotional price has no clear expiry")?
            .1;
        let date = part.split('.').next().unwrap_or("").trim();
        let day = NaiveDate::parse_from_str(date, "%B %d, %Y")
            .context("Promotional expiry is unreadable")?;
        // Midnight UTC is conservative when the provider's promotion ends later in the day.
        expires_at = Some(
            day.succ_opt()
                .context("Invalid promotion date")?
                .and_hms_opt(0, 0, 0)
                .unwrap()
                .and_utc()
                .to_rfc3339(),
        );
    }
    Ok(CatalogRate {
        source: "codex".into(),
        model: model.into(),
        input,
        cache_read: cached.context("Cached-input price missing")?,
        cache_write: write,
        output: output.context("Output price missing")?,
        expires_at,
    })
}

fn anthropic_rates(markdown: &str) -> Result<Vec<CatalogRate>> {
    let table = markdown
        .split_once("## Model pricing")
        .context("Claude pricing section missing")?
        .1
        .split("\n## ")
        .next()
        .unwrap_or("");
    let mut rates = Vec::new();
    for (model, name) in CLAUDE_MODELS {
        let matches: Vec<_> = table
            .lines()
            .filter_map(|line| {
                let cells: Vec<_> = line.split('|').map(str::trim).collect();
                (cells.len() >= 8
                    && (cells[1] == *name
                        || cells[1]
                            .strip_prefix(name)
                            .is_some_and(|rest| rest.starts_with(" ([limited availability]"))))
                .then_some(cells)
            })
            .collect();
        if matches.len() != 1 {
            bail!("Claude pricing is missing or ambiguous for a supported model");
        }
        let c = &matches[0];
        rates.push(CatalogRate {
            source: "claude".into(),
            model: (*model).into(),
            input: dollars(c[2])?,
            cache_write: dollars(c[3])?,
            cache_read: dollars(c[5])?,
            output: dollars(c[6])?,
            expires_at: None,
        });
    }
    Ok(rates)
}

/// Called only on request. Fetches fixed public pages, never local usage information.
pub fn fetch() -> Result<Catalog> {
    let anthropic = std::thread::spawn(|| {
        get_page("https://platform.claude.com/docs/en/about-claude/pricing.md")
    });
    let tasks: Vec<_> = OPENAI_MODELS
        .iter()
        .map(|&model| {
            (
                model,
                std::thread::spawn(move || {
                    get_page(&format!(
                        "https://developers.openai.com/api/docs/models/{model}.md"
                    ))
                }),
            )
        })
        .collect();
    let mut rates = Vec::new();
    for (model, task) in tasks {
        let page = task
            .join()
            .map_err(|_| anyhow::anyhow!("Pricing request failed"))??;
        rates.push(openai_rate(model, &page)?);
    }
    let page = anthropic
        .join()
        .map_err(|_| anyhow::anyhow!("Pricing request failed"))??;
    rates.extend(anthropic_rates(&page)?);
    let now = Utc::now();
    let catalog = Catalog {
        schema: 1,
        revision: now.format("%Y%m%d%H%M%S").to_string().parse()?,
        as_of: now.format("%Y-%m-%d").to_string(),
        rates,
    };
    parse(&serde_json::to_string(&catalog)?)
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn bundled_catalog_and_refresh_cover_the_same_public_models() {
        let bundled = parse(BUNDLED).unwrap();
        let actual: HashSet<_> = bundled
            .rates
            .iter()
            .map(|r| (r.source.as_str(), r.model.as_str()))
            .collect();
        let mut expected: HashSet<(&str, &str)> =
            OPENAI_MODELS.iter().map(|m| ("codex", *m)).collect();
        expected.extend(CLAUDE_MODELS.iter().map(|(m, _)| ("claude", *m)));
        assert_eq!(actual, expected);
    }
    #[test]
    fn parses_provider_pages_without_guessing_missing_prices() {
        let markdown = "Model ID: `gpt-5.6-sol`\n## Pricing\n| Metric | Price | Unit |\n| Input | $4 | 1M tokens |\n| Cached input | $0.4 | 1M tokens |\n| Output | $20 | 1M tokens |\n- promotional pricing is available until November 30, 2026.\n- Cache writes are billed at 1.25x the uncached input token rate.\n## Endpoints\n";
        let parsed = openai_rate("gpt-5.6-sol", markdown).unwrap();
        assert_eq!(
            (
                parsed.input,
                parsed.cache_read,
                parsed.cache_write,
                parsed.output
            ),
            (4., 0.4, 5., 20.)
        );
        assert_eq!(
            parsed.expires_at.as_deref(),
            Some("2026-12-01T00:00:00+00:00")
        );
        assert!(openai_rate("gpt-6-sol", markdown).is_err());
        assert!(openai_rate(
            "gpt-5.6-sol",
            &markdown.replace("| Output | $20 | 1M tokens |", "")
        )
        .is_err());
    }
    #[test]
    fn claude_table_requires_one_exact_short_context_row_per_model() {
        let mut table = "## Model pricing\n".to_string();
        let mut names = HashSet::new();
        for (_, name) in CLAUDE_MODELS {
            if names.insert(name) {
                table.push_str(&format!("| {name} | $2 / MTok | $2.50 / MTok | $4 / MTok | $0.10 / MTok | $10 / MTok |\n"));
            }
        }
        let rates = anthropic_rates(&table).unwrap();
        assert_eq!(rates.len(), CLAUDE_MODELS.len());
        assert_eq!(
            (
                rates[0].input,
                rates[0].cache_read,
                rates[0].cache_write,
                rates[0].output
            ),
            (2., 0.1, 2.5, 10.)
        );
        assert!(anthropic_rates(&table.replace("Claude Fable 5.2", "Different model")).is_err());
    }
}
