#!/usr/bin/env node
/**
 * Structural validation for the Vote Social unified SQL schema.
 *
 * PostgreSQL is not available inside the worker container, so this script
 * statically parses the SQL migrations under `backend/migrations/` and the
 * schema document `docs/SCHEMA.md`, and asserts the invariants the schema
 * promises about itself:
 *
 *   - the migrations exist, are numbered, and are applied in a linear order
 *   - the `vector` (pgvector) extension is enabled in the same schema
 *   - every `CREATE TABLE` is unique and every referenced FK target exists
 *   - every table named in the FEATURES.md / API.md traceability tables is
 *     created by a migration (feature coverage)
 *   - `docs/SCHEMA.md` states the pinned single-unified-schema decision, rules
 *     out a separate vector store, and contains Mermaid ER diagrams
 *   - every table in `docs/SCHEMA.md`'s table reference exists in the
 *     migrations, and every migration table appears in the reference
 *
 * Usage: node scripts/validate-schema.mjs
 */

import { readFileSync, readdirSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const repoRoot = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const migrationsDir = resolve(repoRoot, "backend/migrations");
const schemaDocPath = resolve(repoRoot, "docs/SCHEMA.md");
const featuresPath = resolve(repoRoot, "FEATURES.md");
const apiPath = resolve(repoRoot, "docs/API.md");

const failures = [];
const checks = [];

/** Record the outcome of a single assertion. */
function check(name, fn) {
  try {
    const detail = fn();
    checks.push({ name, ok: true, detail });
  } catch (error) {
    checks.push({ name, ok: false, detail: error.message });
    failures.push(`${name}: ${error.message}`);
  }
}

/** Throw unless `condition` is truthy. */
function assert(condition, message) {
  if (!condition) throw new Error(message);
}

// ---------------------------------------------------------------------------
// Load migrations
// ---------------------------------------------------------------------------

const migrationFiles = readdirSync(migrationsDir)
  .filter((name) => name.endsWith(".sql"))
  .sort();

/**
 * Strip `--` line comments so keyword scans do not match prose in comments.
 *
 * @param {string} sql Raw SQL source.
 * @returns {string} SQL with line comments removed.
 */
function stripComments(sql) {
  return sql
    .split("\n")
    .map((line) => {
      const idx = line.indexOf("--");
      return idx === -1 ? line : line.slice(0, idx);
    })
    .join("\n");
}

const migrations = migrationFiles.map((name) => ({
  name,
  sql: stripComments(readFileSync(join(migrationsDir, name), "utf8")),
}));

const allSql = migrations.map((m) => m.sql).join("\n");

// ---------------------------------------------------------------------------
// Parse CREATE TABLE statements
// ---------------------------------------------------------------------------

/**
 * Extract every `CREATE TABLE <name> ( ... );` block.
 *
 * @returns {{name: string, body: string, file: string}[]}
 */
function parseTables() {
  const tables = [];
  for (const { name: file, sql } of migrations) {
    const re = /CREATE TABLE\s+(?:IF NOT EXISTS\s+)?"?([a-z_][a-z0-9_]*)"?\s*\(/gi;
    let match;
    while ((match = re.exec(sql)) !== null) {
      const tableName = match[1];
      // Walk forward to the matching close paren.
      let depth = 1;
      let i = re.lastIndex;
      while (i < sql.length && depth > 0) {
        if (sql[i] === "(") depth++;
        else if (sql[i] === ")") depth--;
        i++;
      }
      tables.push({ name: tableName, body: sql.slice(re.lastIndex, i - 1), file });
    }
  }
  return tables;
}

const tables = parseTables();
const tableNames = new Set(tables.map((t) => t.name));

// ---------------------------------------------------------------------------
// Checks: migrations
// ---------------------------------------------------------------------------

check("migrations directory contains SQL files", () => {
  assert(migrations.length > 0, "no .sql files found in backend/migrations");
  return `${migrations.length} migrations`;
});

check("migrations are numbered and applied in a linear order", () => {
  const numbers = migrationFiles.map((name) => {
    const m = /^(\d{4})_/.exec(name);
    assert(m, `migration '${name}' is not prefixed with a 4-digit number`);
    return Number(m[1]);
  });
  for (let i = 1; i < numbers.length; i++) {
    assert(
      numbers[i] > numbers[i - 1],
      `migration numbers are not strictly increasing at ${migrationFiles[i]}`,
    );
  }
  return `${numbers[0]}..${numbers[numbers.length - 1]}`;
});

check("pgvector extension is enabled in the unified schema", () => {
  assert(
    /CREATE EXTENSION IF NOT EXISTS vector/i.test(allSql),
    "no `CREATE EXTENSION ... vector` statement found",
  );
  return "vector extension";
});

check("every CREATE TABLE has a unique name", () => {
  const seen = new Map();
  const dupes = [];
  for (const t of tables) {
    if (seen.has(t.name)) dupes.push(`${t.name} (${seen.get(t.name)} & ${t.file})`);
    else seen.set(t.name, t.file);
  }
  assert(dupes.length === 0, `duplicate tables: ${dupes.join(", ")}`);
  return `${tables.length} tables`;
});

check("every table has a primary key", () => {
  const missing = tables
    .filter((t) => !/PRIMARY KEY/i.test(t.body))
    .map((t) => t.name);
  assert(missing.length === 0, `tables without a primary key: ${missing.join(", ")}`);
  return `${tables.length} tables`;
});

check("every foreign key references an existing table", () => {
  const offenders = [];
  for (const t of tables) {
    const re = /(?<![a-z0-9_])REFERENCES\s+"?([a-z_][a-z0-9_]*)"?/gi;
    let m;
    while ((m = re.exec(t.body)) !== null) {
      const target = m[1];
      if (!tableNames.has(target)) {
        offenders.push(`${t.name} -> ${target}`);
      }
    }
  }
  assert(offenders.length === 0, `dangling FK targets: ${offenders.join(", ")}`);
  return "all FK targets resolve";
});

check("deferred ALTER TABLE foreign keys reference existing tables", () => {
  const offenders = [];
  const re = /ALTER TABLE\s+"?([a-z_][a-z0-9_]*)"?[\s\S]*?REFERENCES\s+"?([a-z_][a-z0-9_]*)"?/gi;
  let m;
  while ((m = re.exec(allSql)) !== null) {
    const [, source, target] = m;
    if (!tableNames.has(source)) offenders.push(`ALTER on unknown table ${source}`);
    if (!tableNames.has(target)) offenders.push(`${source} -> ${target}`);
  }
  assert(offenders.length === 0, `bad ALTER TABLE references: ${offenders.join(", ")}`);
  return "deferred FKs resolve";
});

check("the embedding table uses a pgvector column", () => {
  const embedding = tables.find((t) => t.name === "embedding");
  assert(embedding, "no `embedding` table found");
  assert(
    /\bvector\s*\(\s*\d+\s*\)/i.test(embedding.body),
    "embedding table has no `vector(N)` column",
  );
  return "embedding.embedding vector(N)";
});

check("every table with updated_at has the updated_at trigger", () => {
  const withUpdatedAt = tables
    .filter((t) => /\bupdated_at\b/.test(t.body))
    .map((t) => t.name);
  const triggerSql = migrations
    .filter((m) => /set_updated_at/.test(m.sql))
    .map((m) => m.sql)
    .join("\n");
  const listed = new Set(
    [...triggerSql.matchAll(/'([a-z_][a-z0-9_]*)'/g)].map((m) => m[1]),
  );
  const missing = withUpdatedAt.filter((t) => !listed.has(t));
  assert(
    missing.length === 0,
    `tables with updated_at but no trigger: ${missing.join(", ")}`,
  );
  return `${withUpdatedAt.length} tables`;
});

check("append-only ledgers are guarded by triggers", () => {
  for (const table of ["audit_log", "karma_ledger"]) {
    assert(
      new RegExp(`BEFORE UPDATE OR DELETE ON ${table}`, "i").test(allSql),
      `${table} has no append-only trigger`,
    );
  }
  return "audit_log, karma_ledger";
});

// ---------------------------------------------------------------------------
// Checks: feature coverage
// ---------------------------------------------------------------------------

/**
 * Parse the `Primary schema objects` column of a traceability table.
 *
 * @param {string} text Markdown source.
 * @returns {Set<string>} Table names referenced (backticked identifiers).
 */
function traceabilityObjects(text) {
  const objects = new Set();
  for (const line of text.split("\n")) {
    if (!line.startsWith("|")) continue;
    const cells = line.split("|").slice(1, -1).map((c) => c.trim());
    if (cells.length < 3) continue;
    // The schema-objects column is the last cell.
    const schemaCell = cells[cells.length - 1];
    for (const m of schemaCell.matchAll(/`([a-z_][a-z0-9_]*)`/g)) {
      objects.add(m[1]);
    }
  }
  return objects;
}

const featuresText = readFileSync(featuresPath, "utf8");
const apiText = readFileSync(apiPath, "utf8");
const schemaDoc = readFileSync(schemaDocPath, "utf8");

// Objects that are intentionally not created by our migrations.
const EXTERNAL_OBJECTS = new Set(["_sqlx_migrations"]);

check("every schema object named in FEATURES.md exists in the migrations", () => {
  const objects = traceabilityObjects(featuresText);
  const missing = [...objects].filter(
    (o) => !EXTERNAL_OBJECTS.has(o) && !tableNames.has(o),
  );
  assert(missing.length === 0, `missing tables: ${missing.join(", ")}`);
  return `${objects.size} objects`;
});

check("every schema object named in API.md exists in the migrations", () => {
  const objects = traceabilityObjects(apiText);
  const missing = [...objects].filter(
    (o) => !EXTERNAL_OBJECTS.has(o) && !tableNames.has(o),
  );
  assert(missing.length === 0, `missing tables: ${missing.join(", ")}`);
  return `${objects.size} objects`;
});

// ---------------------------------------------------------------------------
// Checks: docs/SCHEMA.md
// ---------------------------------------------------------------------------

check("SCHEMA.md states the pinned single-unified-schema decision", () => {
  assert(
    /single unified (PostgreSQL )?schema/i.test(schemaDoc),
    "the document no longer states the single unified schema decision",
  );
  assert(/pgvector/.test(schemaDoc), "the document no longer mentions pgvector");
  return "single unified schema + pgvector";
});

check("SCHEMA.md rules out a separate vector store", () => {
  assert(
    /no separate vector store/i.test(schemaDoc),
    "the document no longer rules out a separate vector store",
  );
  return "no separate vector store";
});

check("SCHEMA.md contains Mermaid ER diagrams", () => {
  const diagrams = [...schemaDoc.matchAll(/```mermaid\s*\n\s*erDiagram/g)];
  assert(diagrams.length >= 3, `expected >= 3 erDiagram blocks, found ${diagrams.length}`);
  return `${diagrams.length} erDiagram blocks`;
});

check("every table in SCHEMA.md's reference exists in the migrations", () => {
  // The table reference is the markdown table whose first column is `Table`.
  const lines = schemaDoc.split("\n");
  const start = lines.findIndex((l) => /^\|\s*Table\s*\|/.test(l));
  assert(start !== -1, "no `| Table |` reference table found");
  const missing = [];
  let count = 0;
  for (let i = start + 2; i < lines.length; i++) {
    const line = lines[i];
    if (!line.startsWith("|")) break;
    const first = line.split("|")[1]?.trim() ?? "";
    const m = /^`([a-z_][a-z0-9_]*)`$/.exec(first);
    if (!m) continue;
    count++;
    if (!tableNames.has(m[1])) missing.push(m[1]);
  }
  assert(missing.length === 0, `reference tables not in migrations: ${missing.join(", ")}`);
  return `${count} tables documented`;
});

check("every migration table appears in SCHEMA.md's reference", () => {
  const lines = schemaDoc.split("\n");
  const start = lines.findIndex((l) => /^\|\s*Table\s*\|/.test(l));
  const documented = new Set();
  for (let i = start + 2; i < lines.length; i++) {
    const line = lines[i];
    if (!line.startsWith("|")) break;
    const first = line.split("|")[1]?.trim() ?? "";
    const m = /^`([a-z_][a-z0-9_]*)`$/.exec(first);
    if (m) documented.add(m[1]);
  }
  const missing = [...tableNames].filter((t) => !documented.has(t));
  assert(missing.length === 0, `tables missing from reference: ${missing.join(", ")}`);
  return `${tableNames.size} tables`;
});

// ---------------------------------------------------------------------------
// Report
// ---------------------------------------------------------------------------
for (const { name, ok, detail } of checks) {
  console.log(`${ok ? "PASS" : "FAIL"}  ${name}${detail ? ` — ${detail}` : ""}`);
}

if (failures.length > 0) {
  console.error(`\n${failures.length} schema check(s) failed.`);
  process.exit(1);
}

console.log(`\nAll ${checks.length} schema checks passed.`);
