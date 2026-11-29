use tempfile::TempDir;
use usage_lens_mac::{
    pricing::{self, Catalog, CatalogRate},
    store::{self, Rate},
};

fn rate(model: &str, price: f64) -> CatalogRate {
    CatalogRate {
        source: "codex".into(),
        model: model.into(),
        input: price,
        cache_read: price / 10.0,
        cache_write: price * 1.25,
        output: price * 5.0,
        expires_at: None,
    }
}
fn catalog(revision: u64, rates: Vec<CatalogRate>) -> Catalog {
    Catalog {
        schema: 1,
        revision,
        as_of: "2026-11-29".into(),
        rates,
    }
}
fn price(conn: &rusqlite::Connection, name: &str) -> Option<f64> {
    store::rates(conn)
        .unwrap()
        .into_iter()
        .find(|r| r.model == name)
        .map(|r| r.input)
}

#[test]
fn catalog_updates_defaults_but_never_overwrites_custom_rates_or_downgrades() {
    let tmp = TempDir::new().unwrap();
    let conn = store::open(&tmp.path().join("test.sqlite")).unwrap();
    store::save_rate(
        &conn,
        &Rate {
            source: "codex".into(),
            model: "custom".into(),
            input: 99.,
            cache_read: 1.,
            cache_write: 2.,
            output: 3.,
        },
    )
    .unwrap();
    let first = catalog(1, vec![rate("custom", 1.), rate("managed", 2.)]);
    let applied = pricing::apply(&conn, &first, 100).unwrap();
    assert_eq!((applied.added, applied.custom_preserved), (1, 1));
    assert_eq!(
        (price(&conn, "custom"), price(&conn, "managed")),
        (Some(99.), Some(2.))
    );
    let second = catalog(2, vec![rate("custom", 3.), rate("managed", 4.)]);
    pricing::apply(&conn, &second, 100).unwrap();
    assert_eq!(
        (price(&conn, "custom"), price(&conn, "managed")),
        (Some(99.), Some(4.))
    );
    assert!(
        pricing::apply(&conn, &first, 100)
            .unwrap()
            .newer_already_installed
    );
    assert_eq!(price(&conn, "managed"), Some(4.));
    store::save_rate(
        &conn,
        &Rate {
            source: "codex".into(),
            model: "managed".into(),
            input: 77.,
            cache_read: 1.,
            cache_write: 2.,
            output: 3.,
        },
    )
    .unwrap();
    pricing::apply(&conn, &catalog(3, vec![rate("managed", 5.)]), 100).unwrap();
    assert_eq!(price(&conn, "managed"), Some(77.));
}

#[test]
fn expired_or_withdrawn_defaults_stop_pricing_but_custom_rates_survive() {
    let tmp = TempDir::new().unwrap();
    let conn = store::open(&tmp.path().join("test.sqlite")).unwrap();
    let mut promo = rate("promo", 2.);
    promo.expires_at = Some("2026-12-01T08:00:00Z".into());
    let first = catalog(1, vec![promo, rate("other", 2.)]);
    pricing::apply(&conn, &first, 1).unwrap();
    assert_eq!(price(&conn, "promo"), Some(2.));
    let applied = pricing::apply(&conn, &first, 2_000_000_000).unwrap();
    assert_eq!(applied.expired, 1);
    assert_eq!(price(&conn, "promo"), None);
    pricing::apply(&conn, &catalog(2, vec![rate("new", 3.)]), 2_000_000_000).unwrap();
    assert_eq!(price(&conn, "other"), None);
}

#[test]
fn catalog_rejects_invalid_or_unchanged_revision_with_different_prices() {
    let tmp = TempDir::new().unwrap();
    let conn = store::open(&tmp.path().join("test.sqlite")).unwrap();
    let first = catalog(1, vec![rate("one", 2.)]);
    pricing::apply(&conn, &first, 100).unwrap();
    assert!(pricing::apply(&conn, &catalog(1, vec![rate("one", 3.)]), 100).is_err());
    assert_eq!(price(&conn, "one"), Some(2.));
    assert!(pricing::parse(r#"{"schema":1,"revision":1,"as_of":"2026-11-29","rates":[{"source":"codex","model":"one","input":-1,"cache_read":0,"cache_write":0,"output":0}]}"#).is_err());
    assert!(pricing::parse(
        &serde_json::to_string(&catalog(2, vec![rate("one", 1.), rate("one", 2.)])).unwrap()
    )
    .is_err());
}

#[test]
fn default_rates_feed_the_existing_estimate_and_keep_unknown_models_unpriced() {
    let tmp = TempDir::new().unwrap();
    let conn = store::open(&tmp.path().join("test.sqlite")).unwrap();
    let sql="INSERT INTO events VALUES (?1,'codex','structured',?2,?3,1,?4,'high','example',1000000,1000000,0,1000000,0,0,1)";
    conn.execute(sql, rusqlite::params!["one", "thread1", "turn1", "known"])
        .unwrap();
    conn.execute(sql, rusqlite::params!["two", "thread2", "turn2", "unknown"])
        .unwrap();
    let before = store::query(&conn, &store::Filter::default()).unwrap();
    assert_eq!(before.unpriced, 2);
    pricing::apply(&conn, &catalog(1, vec![rate("known", 2.)]), 100).unwrap();
    let after = store::query(&conn, &store::Filter::default()).unwrap();
    assert_eq!(after.unpriced, 1);
    assert!((after.estimate - 12.2).abs() < 1e-9);
}
