//! Regression test: auto-merge must never duplicate (or lose) rows.
//!
//! Each single-row INSERT becomes its own part, and `flush()` runs
//! `merge::merge_all()` as soon as a table holds `auto_merge_parts` parts
//! (shipped default: 8). Merging must be row-preserving: the row count of
//! the table may never change because parts were compacted.
//!
//! These tests use the DEFAULT [`EngineConfig`] merge settings (in
//! particular the default `auto_merge_parts` and the default WAL), insert
//! `N` single-row batches with one flush per row (mirroring one INSERT
//! statement per row), and check — before and after closing and reopening
//! the engine on the same directory — that
//!
//! * `count(*) == N`,
//! * `count(distinct id) == N`,
//! * the physical rows stored in the parts sum to `N`,
//! * fewer than `auto_merge_parts` live parts remain, and
//! * no `.tmp-*` scratch part is left behind.
//!
//! The same checks run for a table with a UNIQUE key and for a plain append
//! table (no uniqueness collapse).

use std::path::{Path, PathBuf};
use std::sync::Arc;

use arrow::array::{Float64Array, Int64Array, StringArray};
use arrow::datatypes::{DataType, Field, Schema, SchemaRef};
use arrow::record_batch::RecordBatch;

use less_catalog::{EngineKind, FieldSpec, SchemaSpec, TableDef, TypeSpec};
use less_common::EngineConfig;
use less_engine::LessEngine;
use less_query::LessSession;

/// The shipped default from `crates/less-common/src/config.rs`; asserted so
/// this test keeps exercising the production setting.
const SHIPPED_AUTO_MERGE_PARTS: usize = 8;

/// Insert counts that straddle the merge trigger (7 < 8 < 9), hit a second
/// merge round (16), and run long enough for many rounds (60, 200).
const INSERT_COUNTS: [usize; 6] = [7, 8, 9, 16, 60, 200];

fn temp_dir(tag: &str) -> PathBuf {
    std::env::temp_dir().join(format!("less-auto-merge-{tag}-{}", uuid::Uuid::new_v4()))
}

fn schema() -> SchemaRef {
    Arc::new(Schema::new(vec![
        Field::new("id", DataType::Int64, false),
        Field::new("city", DataType::Utf8, false),
        Field::new("amount", DataType::Float64, false),
    ]))
}

/// A one-row batch; `id` is unique per row.
fn one_row(id: i64) -> RecordBatch {
    let city = if id % 2 == 0 { "nyc" } else { "sf" };
    RecordBatch::try_new(
        schema(),
        vec![
            Arc::new(Int64Array::from(vec![id])),
            Arc::new(StringArray::from(vec![city])),
            Arc::new(Float64Array::from(vec![id as f64 * 0.5])),
        ],
    )
    .unwrap()
}

/// Table with an `id` sort key, optionally with `id` as its UNIQUE key.
fn table_def(name: &str, unique: bool, sorted: bool) -> TableDef {
    let mut d = TableDef::new(
        name,
        SchemaSpec {
            fields: vec![
                FieldSpec::new("id", TypeSpec::Int64),
                FieldSpec::new("city", TypeSpec::Utf8),
                FieldSpec::new("amount", TypeSpec::Float64),
            ],
        },
        EngineKind::Firefly,
    );
    if sorted {
        d.sort_key = vec!["id".into()];
    }
    if unique {
        d.unique = vec!["id".into()];
    }
    d
}

/// Open with the DEFAULT config: only the data directory differs, so the
/// default `auto_merge_parts` (8) and the default WAL (enabled) apply.
fn open_engine(dir: &Path) -> Arc<LessEngine> {
    let config = EngineConfig::with_data_dir(dir);
    assert_eq!(
        config.auto_merge_parts, SHIPPED_AUTO_MERGE_PARTS,
        "this test must run with the shipped auto_merge_parts default"
    );
    assert!(
        config.wal_enabled,
        "this test must run with the default WAL"
    );
    LessEngine::open(config).unwrap()
}

async fn scalar_i64(session: &LessSession, sql: &str) -> i64 {
    let batches = session.sql_batches(sql).await.unwrap();
    let rows: usize = batches.iter().map(|b| b.num_rows()).sum();
    assert_eq!(rows, 1, "{sql}: expected a single result row");
    let arr = batches[0]
        .column(0)
        .as_any()
        .downcast_ref::<Int64Array>()
        .unwrap_or_else(|| panic!("{sql}: expected an Int64 result"));
    arr.value(0)
}

/// Rows physically stored in the table's parts (independent of metadata).
fn physical_rows(engine: &LessEngine, table: &str) -> u64 {
    let mut rows = 0u64;
    for part in engine.parts(table).unwrap() {
        for batch in engine.read_data_part(&part).unwrap() {
            rows += batch.num_rows() as u64;
        }
    }
    rows
}

/// `.tmp-*` scratch entries anywhere under the table's parts directory.
fn tmp_entries(dir: &Path, table: &str) -> Vec<PathBuf> {
    let parts_dir = dir.join("parts").join(table);
    let mut found = vec![];
    if let Ok(entries) = std::fs::read_dir(&parts_dir) {
        for entry in entries.flatten() {
            if entry.file_name().to_string_lossy().starts_with(".tmp-") {
                found.push(entry.path());
            }
        }
    }
    found
}

fn describe_parts(engine: &LessEngine, table: &str) -> String {
    engine
        .parts(table)
        .unwrap()
        .iter()
        .map(|p| p.summary())
        .collect::<Vec<_>>()
        .join("\n  ")
}

/// Assert the full row-count invariant on the live engine.
async fn assert_rows(
    engine: &Arc<LessEngine>,
    session: &LessSession,
    table: &str,
    n: usize,
    phase: &str,
) {
    let total = scalar_i64(session, &format!("SELECT count(*) FROM {table}")).await;
    let distinct = scalar_i64(session, &format!("SELECT count(DISTINCT id) FROM {table}")).await;
    let physical = physical_rows(engine, table);
    let parts = engine.parts(table).unwrap();
    assert_eq!(
        total,
        n as i64,
        "[{table} N={n} {phase}] count(*) must stay {n}; parts:\n  {}",
        describe_parts(engine, table)
    );
    assert_eq!(
        distinct,
        n as i64,
        "[{table} N={n} {phase}] count(distinct id) must stay {n}; parts:\n  {}",
        describe_parts(engine, table)
    );
    assert_eq!(
        physical,
        n as u64,
        "[{table} N={n} {phase}] rows physically stored in parts must stay {n}; parts:\n  {}",
        describe_parts(engine, table)
    );
    assert_eq!(
        engine.stats(table).unwrap().rows,
        n as u64,
        "[{table} N={n} {phase}] stats() row count must stay {n}"
    );
    assert!(
        parts.len() < SHIPPED_AUTO_MERGE_PARTS,
        "[{table} N={n} {phase}] live parts ({}) must stay below auto_merge_parts; parts:\n  {}",
        parts.len(),
        describe_parts(engine, table)
    );
    // Once the table reached the trigger, a merge must actually have run —
    // otherwise the row-count checks above would pass trivially.
    if n >= SHIPPED_AUTO_MERGE_PARTS {
        assert!(
            parts.iter().any(|p| p.level() > 0),
            "[{table} N={n} {phase}] expected at least one merged part (level > 0); parts:\n  {}",
            describe_parts(engine, table)
        );
    }
}

/// One full case: insert `n` single-row batches, verify, reopen, verify.
async fn run_case(n: usize, unique: bool, sorted: bool) {
    let tag = if unique { "unique" } else { "plain" };
    let dir = temp_dir(&format!("{tag}-{n}"));
    let table = "t";

    {
        let engine = open_engine(&dir);
        engine
            .create_table(table_def(table, unique, sorted))
            .unwrap();
        let session = LessSession::new(engine.clone()).unwrap();
        for i in 0..n {
            engine.insert(table, one_row(i as i64)).unwrap();
            // One INSERT statement per row: the SQL path flushes at the end
            // of every statement, so every row lands in its own part.
            engine.flush(table).unwrap();
        }
        assert_rows(&engine, &session, table, n, "before reopen").await;
        let leftover = tmp_entries(&dir, table);
        assert!(
            leftover.is_empty(),
            "[{table} N={n}] .tmp-* scratch parts left behind: {leftover:?}"
        );
        drop(session);
        drop(engine);
    }

    // Close and reopen the engine on the same directory.
    let engine = open_engine(&dir);
    let session = LessSession::new(engine.clone()).unwrap();
    assert_rows(&engine, &session, table, n, "after reopen").await;
    let leftover = tmp_entries(&dir, table);
    assert!(
        leftover.is_empty(),
        "[{table} N={n}] .tmp-* scratch parts left behind after reopen: {leftover:?}"
    );
    drop(session);
    drop(engine);
    let _ = std::fs::remove_dir_all(&dir);
}

/// A table with a UNIQUE `id` column: merging must preserve every row.
#[tokio::test]
async fn unique_table_row_count_is_stable_across_auto_merges() {
    for n in INSERT_COUNTS {
        run_case(n, true, true).await;
    }
}

/// A plain append table (no UNIQUE key): merging must preserve exact row
/// counts.
#[tokio::test]
async fn plain_table_row_count_is_stable_across_auto_merges() {
    for n in INSERT_COUNTS {
        run_case(n, false, true).await;
    }
}

/// A plain append table with no sort key (the merge takes the arrival-order
/// path through `write_part_sorted`).
#[tokio::test]
async fn unsorted_plain_table_row_count_is_stable_across_auto_merges() {
    for n in INSERT_COUNTS {
        run_case(n, false, false).await;
    }
}
