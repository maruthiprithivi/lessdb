//! `ALTER TABLE … ADD COLUMN` must honour DEFAULT and NULL rules:
//!
//! * existing rows are back-filled with the DEFAULT literal (not the type's
//!   zero value) and later INSERTs that omit the column get the DEFAULT;
//! * without a DEFAULT, existing rows read NULL and the column is nullable;
//! * `NOT NULL` without a DEFAULT is refused on a non-empty table, and the
//!   reported nullability matches what INSERT enforces for added columns;
//! * the DEFAULT survives close/reopen and part merges (VACUUM);
//! * catalogs written before the fix (no `default` / `enforce_not_null`
//!   keys) still load through the serde defaults.

use std::path::{Path, PathBuf};
use std::sync::Arc;

use less_catalog::{EngineKind, FieldSpec, SchemaSpec, TableDef, TypeSpec};
use less_common::EngineConfig;
use less_engine::LessEngine;
use less_query::LessSession;

fn temp_dir(tag: &str) -> PathBuf {
    let dir = std::env::temp_dir().join(format!(
        "less-alter-{tag}-{}-{:?}",
        std::process::id(),
        std::thread::current().id()
    ));
    let _ = std::fs::remove_dir_all(&dir);
    dir
}

async fn open(dir: &Path) -> (Arc<LessEngine>, LessSession) {
    let engine = LessEngine::open(EngineConfig::with_data_dir(dir)).unwrap();
    let session = LessSession::new_async(engine.clone()).await.unwrap();
    (engine, session)
}

/// Open a fresh database and create the `events` table.
async fn setup(dir: &Path) -> (Arc<LessEngine>, LessSession) {
    let (engine, session) = open(dir).await;
    engine.create_table(events_def()).unwrap();
    session.refresh_async().await.unwrap();
    (engine, session)
}

fn events_def() -> TableDef {
    let mut def = TableDef::new(
        "events",
        SchemaSpec {
            fields: vec![
                FieldSpec::new("id", TypeSpec::Int64),
                FieldSpec::new("name", TypeSpec::Utf8),
            ],
        },
        EngineKind::Firefly,
    );
    def.sort_key = vec!["id".into()];
    def.unique = vec!["id".into()];
    def
}

async fn first_col(session: &LessSession, sql: &str) -> Vec<String> {
    session
        .sql_batches(sql)
        .await
        .unwrap()
        .iter()
        .flat_map(|b| {
            (0..b.num_rows())
                .map(|r| arrow::util::display::array_value_to_string(b.column(0), r).unwrap())
        })
        .collect()
}

/// `(column_name, is_nullable)` pairs from DESCRIBE.
async fn describe_nullable(session: &LessSession, table: &str) -> Vec<(String, bool)> {
    let batches = session
        .sql_batches(&format!("DESCRIBE {table}"))
        .await
        .unwrap();
    let mut out = vec![];
    for b in &batches {
        for r in 0..b.num_rows() {
            let name = arrow::util::display::array_value_to_string(b.column(0), r).unwrap();
            let nullable = arrow::util::display::array_value_to_string(b.column(2), r).unwrap();
            out.push((name, nullable == "true"));
        }
    }
    out
}

async fn error_of(session: &LessSession, sql: &str) -> String {
    session.sql_batches(sql).await.unwrap_err().to_string()
}

/// A NULL written to a NOT NULL column is rejected either by the engine's
/// own check ("is NOT NULL") or, one layer up, by Arrow's batch validation
/// ("non-nullable") because the table schema marks the column NOT NULL.
fn assert_not_null_error(err: &str) {
    let lower = err.to_lowercase();
    assert!(
        lower.contains("not null") || lower.contains("non-nullable"),
        "{err}"
    );
}

#[tokio::test]
async fn alter_add_column_default_backfills_existing_rows() {
    let dir = temp_dir("backfill");
    let (_engine, s) = setup(&dir).await;
    s.sql_batches("INSERT INTO events (id, name) VALUES (1, 'a'), (2, 'b')")
        .await
        .unwrap();

    // Integer DEFAULT: pre-existing rows read 7, not the zero value.
    let out = first_col(&s, "ALTER TABLE events ADD COLUMN x BIGINT DEFAULT 7").await;
    assert_eq!(out, vec!["added column 'x' to 'events' (3 columns)"]);
    assert_eq!(
        first_col(&s, "SELECT x FROM events ORDER BY id").await,
        vec!["7", "7"]
    );

    // String DEFAULT with spaces.
    s.sql_batches("ALTER TABLE events ADD COLUMN note TEXT DEFAULT 'hello world'")
        .await
        .unwrap();
    assert_eq!(
        first_col(&s, "SELECT note FROM events ORDER BY id").await,
        vec!["hello world", "hello world"]
    );

    // Later INSERTs that omit the columns also get the DEFAULT...
    s.sql_batches("INSERT INTO events (id, name) VALUES (3, 'c')")
        .await
        .unwrap();
    assert_eq!(
        first_col(&s, "SELECT x FROM events WHERE id = 3").await,
        vec!["7"]
    );
    assert_eq!(
        first_col(&s, "SELECT note FROM events WHERE id = 3").await,
        vec!["hello world"]
    );

    // ...while explicit values still win.
    s.sql_batches("INSERT INTO events (id, name, x) VALUES (4, 'd', 99)")
        .await
        .unwrap();
    assert_eq!(
        first_col(&s, "SELECT x FROM events WHERE id = 4").await,
        vec!["99"]
    );
}

#[tokio::test]
async fn alter_add_column_quoted_null_backfills_and_defaults_to_text() {
    let dir = temp_dir("quoted-null");
    let (_engine, s) = setup(&dir).await;
    s.sql_batches("INSERT INTO events (id, name) VALUES (1, 'a')")
        .await
        .unwrap();

    for (col, literal) in [("single_quote", "'NULL'"), ("double_quote", "\"NULL\"")] {
        s.sql_batches(&format!(
            "ALTER TABLE events ADD COLUMN {col} TEXT DEFAULT {literal} NOT NULL"
        ))
        .await
        .unwrap();
        assert_eq!(
            first_col(&s, &format!("SELECT {col} FROM events WHERE id = 1")).await,
            vec!["NULL"]
        );
    }
    s.sql_batches("ALTER TABLE events ADD COLUMN null_value TEXT DEFAULT NULL")
        .await
        .unwrap();
    s.sql_batches("INSERT INTO events (id, name) VALUES (2, 'b')")
        .await
        .unwrap();
    for col in ["single_quote", "double_quote"] {
        assert_eq!(
            first_col(&s, &format!("SELECT {col} FROM events WHERE id = 2")).await,
            vec!["NULL"]
        );
    }
    assert_eq!(
        first_col(
            &s,
            "SELECT id FROM events WHERE null_value IS NULL ORDER BY id"
        )
        .await,
        vec!["1", "2"]
    );
    std::fs::remove_dir_all(&dir).unwrap();
}

#[tokio::test]
async fn alter_add_column_default_literal_types() {
    let dir = temp_dir("literals");
    let (_engine, s) = setup(&dir).await;
    s.sql_batches("INSERT INTO events (id, name) VALUES (1, 'a'), (2, 'b')")
        .await
        .unwrap();

    s.sql_batches("ALTER TABLE events ADD COLUMN n BIGINT DEFAULT -5")
        .await
        .unwrap();
    s.sql_batches("ALTER TABLE events ADD COLUMN f DOUBLE DEFAULT 1.5")
        .await
        .unwrap();
    s.sql_batches("ALTER TABLE events ADD COLUMN ok BOOLEAN DEFAULT true")
        .await
        .unwrap();
    s.sql_batches("ALTER TABLE events ADD COLUMN s TEXT DEFAULT 'two words'")
        .await
        .unwrap();

    assert_eq!(
        first_col(&s, "SELECT n FROM events ORDER BY id").await,
        vec!["-5", "-5"]
    );
    assert_eq!(
        first_col(&s, "SELECT f FROM events ORDER BY id").await,
        vec!["1.5", "1.5"]
    );
    assert_eq!(
        first_col(&s, "SELECT ok FROM events ORDER BY id").await,
        vec!["true", "true"]
    );
    assert_eq!(
        first_col(&s, "SELECT s FROM events ORDER BY id").await,
        vec!["two words", "two words"]
    );

    // A row that omits every defaulted column gets all four literals.
    s.sql_batches("INSERT INTO events (id, name) VALUES (3, 'c')")
        .await
        .unwrap();
    assert_eq!(
        first_col(&s, "SELECT n FROM events WHERE id = 3").await,
        vec!["-5"]
    );
    assert_eq!(
        first_col(&s, "SELECT f FROM events WHERE id = 3").await,
        vec!["1.5"]
    );
    assert_eq!(
        first_col(&s, "SELECT ok FROM events WHERE id = 3").await,
        vec!["true"]
    );
    assert_eq!(
        first_col(&s, "SELECT s FROM events WHERE id = 3").await,
        vec!["two words"]
    );
}

#[tokio::test]
async fn alter_add_column_without_default_reads_null_and_reports_nullable() {
    let dir = temp_dir("nullable");
    let (_engine, s) = setup(&dir).await;
    s.sql_batches("INSERT INTO events (id, name) VALUES (1, 'a'), (2, 'b')")
        .await
        .unwrap();

    s.sql_batches("ALTER TABLE events ADD COLUMN y BIGINT")
        .await
        .unwrap();
    // Existing rows are NULL, not 0.
    assert_eq!(
        first_col(&s, "SELECT count(*) FROM events WHERE y IS NULL").await,
        vec!["2"]
    );
    assert_eq!(
        describe_nullable(&s, "events").await,
        vec![
            ("id".to_string(), true),
            ("name".to_string(), true),
            ("y".to_string(), true),
        ]
    );
    // information_schema agrees with DESCRIBE.
    assert_eq!(
        first_col(
            &s,
            "SELECT is_nullable FROM information_schema.columns \
             WHERE table_name = 'events' AND column_name = 'y'"
        )
        .await,
        vec!["YES"]
    );
    // INSERT … NULL is accepted and reads back NULL, as advertised.
    s.sql_batches("INSERT INTO events (id, name, y) VALUES (3, 'c', NULL)")
        .await
        .unwrap();
    assert_eq!(
        first_col(&s, "SELECT count(*) FROM events WHERE y IS NULL").await,
        vec!["3"]
    );
}

#[tokio::test]
async fn alter_add_column_not_null_requires_default_on_nonempty_table() {
    let dir = temp_dir("notnull");
    let (_engine, s) = setup(&dir).await;
    s.sql_batches("INSERT INTO events (id, name) VALUES (1, 'a')")
        .await
        .unwrap();

    // NOT NULL without DEFAULT on a non-empty table is refused and the
    // schema is left untouched.
    let err = error_of(&s, "ALTER TABLE events ADD COLUMN z BIGINT NOT NULL").await;
    assert!(err.contains("NOT NULL"), "{err}");
    assert!(err.contains("DEFAULT"), "{err}");
    assert_eq!(
        first_col(&s, "SHOW COLUMNS FROM events").await,
        vec!["id", "name"]
    );

    // NOT NULL DEFAULT (both orders) is allowed and back-filled.
    s.sql_batches("ALTER TABLE events ADD COLUMN z BIGINT NOT NULL DEFAULT 9")
        .await
        .unwrap();
    assert_eq!(
        first_col(&s, "SELECT z FROM events ORDER BY id").await,
        vec!["9"]
    );
    assert_eq!(
        describe_nullable(&s, "events").await.last(),
        Some(&("z".to_string(), false))
    );
    // Inserts that omit z get the DEFAULT; explicit NULL is refused.
    s.sql_batches("INSERT INTO events (id, name) VALUES (2, 'b')")
        .await
        .unwrap();
    assert_eq!(
        first_col(&s, "SELECT z FROM events WHERE id = 2").await,
        vec!["9"]
    );
    let err = error_of(&s, "INSERT INTO events (id, name, z) VALUES (3, 'c', NULL)").await;
    assert_not_null_error(&err);
    assert_eq!(
        first_col(&s, "SELECT count(*) FROM events WHERE id = 3").await,
        vec!["0"]
    );

    // DEFAULT … NOT NULL (the other order) behaves identically.
    s.sql_batches("ALTER TABLE events ADD COLUMN w BIGINT DEFAULT 4 NOT NULL")
        .await
        .unwrap();
    assert_eq!(
        first_col(&s, "SELECT w FROM events ORDER BY id").await,
        vec!["4", "4"]
    );
}

#[tokio::test]
async fn alter_add_column_not_null_allowed_on_empty_table() {
    let dir = temp_dir("notnull-empty");
    let (_engine, s) = setup(&dir).await;

    // No rows to back-fill, so no DEFAULT is required.
    s.sql_batches("ALTER TABLE events ADD COLUMN z BIGINT NOT NULL")
        .await
        .unwrap();
    assert_eq!(
        describe_nullable(&s, "events").await.last(),
        Some(&("z".to_string(), false))
    );
    // …but an INSERT that omits z would produce NULL and is refused.
    let err = error_of(&s, "INSERT INTO events (id, name) VALUES (1, 'a')").await;
    assert_not_null_error(&err);
}

#[tokio::test]
async fn alter_add_column_invalid_default_leaves_schema_unchanged() {
    let dir = temp_dir("bad-default");
    let (_engine, s) = setup(&dir).await;
    s.sql_batches("INSERT INTO events (id, name) VALUES (1, 'a')")
        .await
        .unwrap();
    let ddl = first_col(&s, "SHOW CREATE TABLE events").await;

    for sql in [
        "ALTER TABLE events ADD COLUMN bad BIGINT DEFAULT 'not a number'",
        "ALTER TABLE events ADD COLUMN bad BIGINT DEFAULT 1.5",
        "ALTER TABLE events ADD COLUMN bad BOOLEAN DEFAULT 12x",
    ] {
        let err = error_of(&s, sql).await;
        assert!(err.contains("DEFAULT"), "{sql}: {err}");
        assert_eq!(
            first_col(&s, "SHOW COLUMNS FROM events").await,
            vec!["id", "name"],
            "{sql}"
        );
        assert_eq!(
            first_col(&s, "SHOW CREATE TABLE events").await,
            ddl,
            "{sql}"
        );
    }

    // The table is still usable after the rejected ALTERs.
    s.sql_batches("INSERT INTO events (id, name) VALUES (2, 'b')")
        .await
        .unwrap();
    assert_eq!(
        first_col(&s, "SELECT count(*) FROM events").await,
        vec!["2"]
    );
}

#[tokio::test]
async fn alter_add_column_default_survives_reopen_and_merge() {
    let dir = temp_dir("reopen");
    {
        let (_engine, s) = setup(&dir).await;
        s.sql_batches("INSERT INTO events (id, name) VALUES (1, 'a'), (2, 'b')")
            .await
            .unwrap();
        s.sql_batches("ALTER TABLE events ADD COLUMN x BIGINT DEFAULT 7")
            .await
            .unwrap();
        s.sql_batches("INSERT INTO events (id, name) VALUES (3, 'c')")
            .await
            .unwrap();
    }

    // Reopen: the catalog carries the DEFAULT and the parts carry the
    // back-filled values.
    let manifest = std::fs::read_to_string(dir.join("catalog/events.json")).unwrap();
    assert!(manifest.contains("\"default\": \"7\""), "{manifest}");
    let (engine, s) = open(&dir).await;
    assert_eq!(
        first_col(&s, "SELECT x FROM events ORDER BY id").await,
        vec!["7", "7", "7"]
    );
    s.sql_batches("INSERT INTO events (id, name) VALUES (4, 'd')")
        .await
        .unwrap();
    assert_eq!(
        first_col(&s, "SELECT x FROM events WHERE id = 4").await,
        vec!["7"]
    );

    // A part merge (VACUUM) must preserve the values, and new inserts must
    // still pick up the DEFAULT afterwards.
    assert!(engine.parts("events").unwrap().len() >= 2);
    s.sql_batches("VACUUM").await.unwrap();
    assert_eq!(engine.parts("events").unwrap().len(), 1);
    assert_eq!(
        first_col(&s, "SELECT x FROM events ORDER BY id").await,
        vec!["7", "7", "7", "7"]
    );
    s.sql_batches("INSERT INTO events (id, name) VALUES (5, 'e')")
        .await
        .unwrap();
    s.sql_batches("VACUUM").await.unwrap();
    assert_eq!(
        first_col(&s, "SELECT x FROM events ORDER BY id").await,
        vec!["7", "7", "7", "7", "7"]
    );
}

/// A catalog written by 83560d9 has no `default` / `enforce_not_null` keys;
/// the serde defaults must load it as `None` / `false`.
#[tokio::test]
async fn alter_add_column_catalog_written_by_83560d9_still_loads() {
    let dir = temp_dir("old-catalog");
    {
        let (_engine, s) = setup(&dir).await;
        s.sql_batches("INSERT INTO events (id, name) VALUES (1, 'a')")
            .await
            .unwrap();
        s.sql_batches("ALTER TABLE events ADD COLUMN x BIGINT DEFAULT 7")
            .await
            .unwrap();
    }

    // Strip the fields added by the fix to mimic a catalog written by
    // 83560d9.
    let path = dir.join("catalog/events.json");
    let text = std::fs::read_to_string(&path).unwrap();
    let mut manifest: serde_json::Value = serde_json::from_str(&text).unwrap();
    let fields = manifest["schema"]["fields"].as_array_mut().unwrap();
    let mut stripped = false;
    for field in fields.iter_mut() {
        let obj = field.as_object_mut().unwrap();
        stripped |= obj.remove("default").is_some();
        obj.remove("enforce_not_null");
    }
    assert!(
        stripped,
        "the fix should have persisted the DEFAULT: {text}"
    );
    std::fs::write(&path, serde_json::to_string_pretty(&manifest).unwrap()).unwrap();

    // The old-format catalog loads; x is a plain nullable column whose
    // back-filled values are still in the parts, and new rows get NULL.
    let (_engine, s) = open(&dir).await;
    assert_eq!(
        first_col(&s, "SELECT x FROM events ORDER BY id").await,
        vec!["7"]
    );
    assert_eq!(
        describe_nullable(&s, "events").await.last(),
        Some(&("x".to_string(), true))
    );
    s.sql_batches("INSERT INTO events (id, name) VALUES (2, 'b')")
        .await
        .unwrap();
    assert_eq!(
        first_col(&s, "SELECT count(*) FROM events WHERE x IS NULL").await,
        vec!["1"]
    );
}

#[tokio::test]
async fn alter_add_column_ignores_codec_and_drop_is_unchanged() {
    let dir = temp_dir("codec-drop");
    let (_engine, s) = setup(&dir).await;
    s.sql_batches("INSERT INTO events (id, name) VALUES (1, 'a'), (2, 'b')")
        .await
        .unwrap();

    // CODEC stays accepted and ignored; without DEFAULT the column is NULL.
    s.sql_batches("ALTER TABLE events ADD COLUMN c BIGINT CODEC(ZSTD(3))")
        .await
        .unwrap();
    assert_eq!(
        first_col(&s, "SELECT count(*) FROM events WHERE c IS NULL").await,
        vec!["2"]
    );
    // …and with DEFAULT it is honoured.
    s.sql_batches("ALTER TABLE events ADD COLUMN d BIGINT DEFAULT 3 CODEC(ZSTD); -- NOT NULL")
        .await
        .unwrap();
    assert!(
        describe_nullable(&s, "events")
            .await
            .contains(&("d".into(), true))
    );
    assert_eq!(
        first_col(&s, "SELECT d FROM events ORDER BY id").await,
        vec!["3", "3"]
    );

    // DROP COLUMN behaviour is unchanged.
    s.sql_batches("ALTER TABLE events DROP COLUMN c")
        .await
        .unwrap();
    assert_eq!(
        first_col(&s, "SHOW COLUMNS FROM events").await,
        vec!["id", "name", "d"]
    );
    assert_eq!(
        first_col(&s, "SELECT d FROM events ORDER BY id").await,
        vec!["3", "3"]
    );
    let err = error_of(&s, "ALTER TABLE events DROP COLUMN id").await;
    assert!(err.contains("sort key"), "{err}");
    let err = error_of(&s, "ALTER TABLE events DROP COLUMN nope").await;
    assert!(err.contains("does not exist"), "{err}");
}
