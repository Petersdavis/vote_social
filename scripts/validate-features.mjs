#!/usr/bin/env node
/**
 * Structural validation for `FEATURES.md`.
 *
 * `FEATURES.md` is the authoritative, USER-perspective feature list that both
 * the API and the (single unified) SQL schema are derived from, so it has to
 * stay machine-checkable. This script asserts the invariants the document
 * promises about itself:
 *
 *   - every numbered feature section contains at least one bullet
 *   - every bullet is framed from the USER perspective and names the state the
 *     SYSTEM must persist (the `USER can … SYSTEM persists …` shape)
 *   - every bullet names a known actor (USER / VOTER / CANDIDATE / ORG ADMIN /
 *     JOURNALIST / PLATFORM ADMIN / SYSTEM)
 *   - every numbered feature section has a row in the traceability table, and
 *     every traceability row points at a section that exists
 *   - the pinned single-unified-schema decision is still stated
 *
 * Usage: node scripts/validate-features.mjs [path/to/FEATURES.md]
 */

import { readFileSync } from "node:fs";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const repoRoot = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const featuresPath = resolve(repoRoot, process.argv[2] ?? "FEATURES.md");

const ACTORS = [
  "USER",
  "VOTER",
  "CANDIDATE",
  "ORG ADMIN",
  "JOURNALIST",
  "PLATFORM ADMIN",
  "SYSTEM",
];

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
// Parse the document into sections and bullets
// ---------------------------------------------------------------------------

/**
 * Split the markdown into `## ` sections.
 *
 * @returns {{title: string, heading: string, lines: string[]}[]}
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

/**
 * Join a section's lines into logical bullets.
 *
 * A bullet starts with `- ` and continues on following lines until the next
 * bullet, blank line, or heading. Continuation lines are joined with a space so
 * the shape checks see one string per bullet.
 *
 * @returns {string[]}
 */
function extractBullets(lines) {
  const bullets = [];
  let buffer = null;
  for (const line of lines) {
    if (line.startsWith("- ")) {
      if (buffer !== null) bullets.push(buffer);
      buffer = line.slice(2).trim();
    } else if (buffer !== null && line.trim() !== "" && !line.startsWith("#")) {
      buffer += ` ${line.trim()}`;
    } else if (line.trim() === "") {
      if (buffer !== null) bullets.push(buffer);
      buffer = null;
    }
  }
  if (buffer !== null) bullets.push(buffer);
  return bullets;
}

/** True when the heading is a numbered feature section (`## 3a. …`). */
function isFeatureSection(heading) {
  return /^\d+[a-z]?\.\s/.test(heading);
}

/** Extract the section number (`3a`) from a numbered heading. */
function sectionNumber(heading) {
  return /^(\d+[a-z]?)\./.exec(heading)?.[1] ?? null;
}

const text = readFileSync(featuresPath, "utf8");
const sections = splitSections(text);
const featureSections = sections.filter((section) =>
  isFeatureSection(section.heading),
);

// ---------------------------------------------------------------------------
// Checks
// ---------------------------------------------------------------------------

check("document declares numbered feature sections", () => {
  assert(
    featureSections.length >= 20,
    `expected at least 20 numbered sections, found ${featureSections.length}`,
  );
  return `${featureSections.length} sections`;
});

check("every feature section has at least one bullet", () => {
  const empty = featureSections
    .filter((section) => extractBullets(section.lines).length === 0)
    .map((section) => section.heading);
  assert(empty.length === 0, `sections without bullets: ${empty.join(", ")}`);
  return `${featureSections.length} sections populated`;
});

const allBullets = featureSections.flatMap((section) =>
  extractBullets(section.lines).map((bullet) => ({
    section: section.heading,
    bullet,
  })),
);

check("every bullet names a known actor", () => {
  const offenders = allBullets
    .filter(
      ({ bullet }) =>
        !ACTORS.some((actor) => bullet.startsWith(`**${actor}**`)),
    )
    .map(({ section, bullet }) => `${section} → ${bullet.slice(0, 60)}…`);
  assert(
    offenders.length === 0,
    `bullets without a recognised actor:\n  ${offenders.join("\n  ")}`,
  );
  return `${allBullets.length} bullets`;
});

check("every bullet is framed from the USER perspective", () => {
  // A bullet is either a USER-perspective capability ("USER can …") or a
  // SYSTEM guarantee ("SYSTEM persists/enforces …"). Both are required by the
  // document's own conventions; anything else is malformed.
  // Compound actors are allowed too, e.g. "**CANDIDATE** and **ORG ADMIN** can".
  const offenders = allBullets
    .filter(
      ({ bullet }) =>
        !/^\*\*(USER|VOTER|CANDIDATE|ORG ADMIN|JOURNALIST|PLATFORM ADMIN)\*\*( and \*\*(USER|VOTER|CANDIDATE|ORG ADMIN|JOURNALIST|PLATFORM ADMIN)\*\*)* can\b/.test(
          bullet,
        ) && !/^\*\*SYSTEM\*\* \w+/.test(bullet),
    )
    .map(({ section, bullet }) => `${section} → ${bullet.slice(0, 60)}…`);
  assert(
    offenders.length === 0,
    `bullets that are neither "ACTOR can …" nor "SYSTEM <verb> …":\n  ${offenders.join("\n  ")}`,
  );
  return `${allBullets.length} bullets`;
});

check("every bullet names the state the SYSTEM must persist", () => {
  const offenders = allBullets
    .filter(({ bullet }) => !/\*\*SYSTEM\*\*/.test(bullet))
    .map(({ section, bullet }) => `${section} → ${bullet.slice(0, 60)}…`);
  assert(
    offenders.length === 0,
    `bullets without a SYSTEM persistence clause:\n  ${offenders.join("\n  ")}`,
  );
  return `${allBullets.length} bullets`;
});

check("every bullet states a persistence or enforcement verb", () => {
  const verbs = /\b(persists?|enforces?|derives?|returns?|serves?|exposes?|computes?|maintains?|records?|validates?|processes?|runs?|keeps?|awards?|generates?|re-embeds?|backfills?|restricts?|rate-limits?|auto-assigns?|resolves?|supports?|rejects?|invalidates?)\b/;
  const offenders = allBullets
    .filter(({ bullet }) => !verbs.test(bullet))
    .map(({ section, bullet }) => `${section} → ${bullet.slice(0, 60)}…`);
  assert(
    offenders.length === 0,
    `bullets without a persistence/enforcement verb:\n  ${offenders.join("\n  ")}`,
  );
  return `${allBullets.length} bullets`;
});

// --- Traceability table -----------------------------------------------------

const traceability = sections.find((section) =>
  section.heading.startsWith("Traceability"),
);

check("document contains a traceability table", () => {
  assert(traceability, "no `## Traceability …` section found");
  return traceability.heading;
});

/** Parse the traceability table into `{number, api, schema}` rows. */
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
    .map(([label, api, schema]) => ({
      number: /^(\d+[a-z]?)\./.exec(label)?.[1] ?? null,
      api,
      schema,
    }));
}

const rows = traceability ? parseTraceabilityRows(traceability.lines) : [];

check("every feature section has a traceability row", () => {
  const documented = new Set(rows.map((row) => row.number));
  const missing = featureSections
    .map((section) => sectionNumber(section.heading))
    .filter((number) => !documented.has(number));
  assert(
    missing.length === 0,
    `sections missing from the traceability table: ${missing.join(", ")}`,
  );
  return `${rows.length} rows`;
});

check("every traceability row points at an existing section", () => {
  const existing = new Set(
    featureSections.map((section) => sectionNumber(section.heading)),
  );
  const orphans = rows
    .map((row) => row.number)
    .filter((number) => !existing.has(number));
  assert(
    orphans.length === 0,
    `traceability rows for unknown sections: ${orphans.join(", ")}`,
  );
  return `${rows.length} rows`;
});

check("every traceability row names an API surface and schema objects", () => {
  const offenders = rows
    .filter((row) => row.api === "" || row.schema === "")
    .map((row) => row.number);
  assert(
    offenders.length === 0,
    `rows with an empty API or schema cell: ${offenders.join(", ")}`,
  );
  return `${rows.length} rows`;
});

// --- Pinned decisions -------------------------------------------------------

check("pinned single-unified-schema decision is stated", () => {
  assert(
    /single unified (PostgreSQL )?schema/i.test(text),
    "the document no longer states the single unified schema decision",
  );
  assert(
    /pgvector/.test(text),
    "the document no longer mentions pgvector in the unified schema",
  );
  return "single unified schema + pgvector";
});

check("no separate vector store is introduced", () => {
  assert(
    /no separate vector store/i.test(text),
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
  console.error(`\n${failures.length} feature check(s) failed.`);
  process.exit(1);
}

console.log(`\nAll ${checks.length} feature checks passed.`);
