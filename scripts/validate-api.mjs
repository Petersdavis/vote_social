#!/usr/bin/env node
/**
 * Structural validation for `docs/API.md`.
 *
 * `docs/API.md` is the authoritative API layer definition derived from
 * `FEATURES.md`. This script asserts the invariants the document promises about
 * itself and its relationship to the feature list:
 *
 *   - every numbered API section contains at least one endpoint row
 *   - every endpoint row uses a valid HTTP method and an absolute path
 *   - every numbered API section has a row in the traceability table, and every
 *     traceability row points at a section that exists
 *   - every numbered API section maps to a matching numbered section in
 *     `FEATURES.md` (the feature set is fully translated into endpoints)
 *   - the pinned single-unified-schema + pgvector decision is still stated
 *
 * Usage: node scripts/validate-api.mjs [path/to/API.md]
 */

import { readFileSync } from "node:fs";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const repoRoot = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const apiPath = resolve(repoRoot, process.argv[2] ?? "docs/API.md");
const featuresPath = resolve(repoRoot, "FEATURES.md");

const HTTP_METHODS = ["GET", "POST", "PUT", "PATCH", "DELETE"];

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
// Parsing helpers
// ---------------------------------------------------------------------------

/**
 * Split markdown into `## ` sections.
 *
 * @returns {{heading: string, lines: string[]}[]}
 */
function splitSections(text) {
  const sections = [];
  let current = null;
  for (const line of text.split("\n")) {
    if (line.startsWith("## ")) {
      current = { heading: line.slice(3).trim(), lines: [] };
      sections.push(current);
    } else if (current) {
      current.lines.push(line);
    }
  }
  return sections;
}

/** True when the heading is a numbered section (`## 3a. …`). */
function isNumberedSection(heading) {
  return /^\d+[a-z]?\.\s/.test(heading);
}

/** Extract the section number (`3a`) from a numbered heading. */
function sectionNumber(heading) {
  return /^(\d+[a-z]?)\./.exec(heading)?.[1] ?? null;
}

/**
 * Parse endpoint rows from a section's markdown table.
 *
 * Endpoint rows are table rows whose first cell is a backticked HTTP method.
 *
 * @returns {{method: string, path: string, actor: string}[]}
 */
function parseEndpointRows(lines) {
  const rows = [];
  for (const line of lines) {
    if (!line.startsWith("|")) continue;
    const cells = line
      .split("|")
      .slice(1, -1)
      .map((cell) => cell.trim());
    if (cells.length < 3) continue;
    const methodMatch = /^`([A-Z]+)`$/.exec(cells[0]);
    if (!methodMatch) continue;
    const pathMatch = /^`([^`]+)`$/.exec(cells[1]);
    rows.push({
      method: methodMatch[1],
      path: pathMatch ? pathMatch[1] : cells[1],
      actor: cells[2],
    });
  }
  return rows;
}

/**
 * Parse the traceability table into `{number, feature, schema}` rows.
 *
 * @returns {{number: string|null, feature: string, schema: string}[]}
 */
function parseTraceabilityRows(lines) {
  return lines
    .filter((line) => line.startsWith("|"))
    .map((line) =>
      line
        .split("|")
        .slice(1, -1)
        .map((cell) => cell.trim()),
    )
    .filter((cells) => cells.length >= 3 && /^\d+[a-z]?\./.test(cells[0]))
    .map(([label, feature, schema]) => ({
      number: /^(\d+[a-z]?)\./.exec(label)?.[1] ?? null,
      feature,
      schema,
    }));
}

// ---------------------------------------------------------------------------
// Load documents
// ---------------------------------------------------------------------------

const apiText = readFileSync(apiPath, "utf8");
const featuresText = readFileSync(featuresPath, "utf8");

const apiSections = splitSections(apiText);
const apiNumbered = apiSections.filter((section) =>
  isNumberedSection(section.heading),
);

const featureSections = splitSections(featuresText).filter((section) =>
  isNumberedSection(section.heading),
);
const featureNumbers = new Set(
  featureSections.map((section) => sectionNumber(section.heading)),
);

// ---------------------------------------------------------------------------
// Checks
// ---------------------------------------------------------------------------

check("document declares numbered API sections", () => {
  assert(
    apiNumbered.length >= 20,
    `expected at least 20 numbered sections, found ${apiNumbered.length}`,
  );
  return `${apiNumbered.length} sections`;
});

check("every API section has at least one endpoint", () => {
  const empty = apiNumbered
    .filter((section) => parseEndpointRows(section.lines).length === 0)
    .map((section) => section.heading);
  assert(empty.length === 0, `sections without endpoints: ${empty.join(", ")}`);
  return `${apiNumbered.length} sections populated`;
});

const allEndpoints = apiNumbered.flatMap((section) =>
  parseEndpointRows(section.lines).map((row) => ({ section: section.heading, ...row })),
);

check("every endpoint uses a valid HTTP method", () => {
  const offenders = allEndpoints
    .filter(({ method }) => !HTTP_METHODS.includes(method))
    .map(({ section, method }) => `${section} → ${method}`);
  assert(offenders.length === 0, `invalid methods:\n  ${offenders.join("\n  ")}`);
  return `${allEndpoints.length} endpoints`;
});

check("every endpoint path is absolute", () => {
  const offenders = allEndpoints
    .filter(({ path }) => !path.startsWith("/"))
    .map(({ section, path }) => `${section} → ${path}`);
  assert(offenders.length === 0, `non-absolute paths:\n  ${offenders.join("\n  ")}`);
  return `${allEndpoints.length} endpoints`;
});

check("every endpoint names an actor", () => {
  const offenders = allEndpoints
    .filter(({ actor }) => actor === "")
    .map(({ section, path }) => `${section} → ${path}`);
  assert(offenders.length === 0, `endpoints without an actor:\n  ${offenders.join("\n  ")}`);
  return `${allEndpoints.length} endpoints`;
});

// --- Traceability -----------------------------------------------------------

const traceability = apiSections.find((section) =>
  section.heading.startsWith("Traceability"),
);

check("document contains a traceability table", () => {
  assert(traceability, "no `## Traceability …` section found");
  return traceability.heading;
});

const rows = traceability ? parseTraceabilityRows(traceability.lines) : [];

check("every API section has a traceability row", () => {
  const documented = new Set(rows.map((row) => row.number));
  const missing = apiNumbered
    .map((section) => sectionNumber(section.heading))
    .filter((number) => !documented.has(number));
  assert(missing.length === 0, `sections missing from traceability: ${missing.join(", ")}`);
  return `${rows.length} rows`;
});

check("every traceability row points at an existing API section", () => {
  const existing = new Set(apiNumbered.map((section) => sectionNumber(section.heading)));
  const orphans = rows.map((row) => row.number).filter((number) => !existing.has(number));
  assert(orphans.length === 0, `traceability rows for unknown sections: ${orphans.join(", ")}`);
  return `${rows.length} rows`;
});

check("every traceability row names a feature section and schema objects", () => {
  const offenders = rows
    .filter((row) => row.feature === "" || row.schema === "")
    .map((row) => row.number);
  assert(offenders.length === 0, `rows with an empty feature or schema cell: ${offenders.join(", ")}`);
  return `${rows.length} rows`;
});

// --- Feature coverage -------------------------------------------------------

check("every API section maps to a FEATURES.md section", () => {
  const missing = apiNumbered
    .map((section) => sectionNumber(section.heading))
    .filter((number) => !featureNumbers.has(number));
  assert(
    missing.length === 0,
    `API sections with no matching FEATURES.md section: ${missing.join(", ")}`,
  );
  return `${apiNumbered.length} sections mapped`;
});

check("every FEATURES.md section is translated into an API section", () => {
  const apiNumbers = new Set(apiNumbered.map((section) => sectionNumber(section.heading)));
  const untranslated = [...featureNumbers].filter((number) => !apiNumbers.has(number));
  assert(
    untranslated.length === 0,
    `FEATURES.md sections with no API section: ${untranslated.join(", ")}`,
  );
  return `${featureNumbers.size} feature sections covered`;
});

// --- Pinned decisions -------------------------------------------------------

check("pinned single-unified-schema decision is stated", () => {
  assert(
    /single unified (PostgreSQL )?schema/i.test(apiText),
    "the document no longer states the single unified schema decision",
  );
  assert(/pgvector/.test(apiText), "the document no longer mentions pgvector");
  return "single unified schema + pgvector";
});

check("no separate vector store is introduced", () => {
  assert(
    /no separate vector store/i.test(apiText),
    "the document no longer rules out a separate vector store",
  );
  return "no separate vector store";
});

// ---------------------------------------------------------------------------
// Report
// ---------------------------------------------------------------------------
for (const { name, ok, detail } of checks) {
  console.log(`${ok ? "PASS" : "FAIL"}  ${name}${detail ? ` — ${detail}` : ""}`);
}

if (failures.length > 0) {
  console.error(`\n${failures.length} API check(s) failed.`);
  process.exit(1);
}

console.log(`\nAll ${checks.length} API checks passed.`);
