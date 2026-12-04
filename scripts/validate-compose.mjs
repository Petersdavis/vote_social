#!/usr/bin/env node
/**
 * Structural validation for the Vote Social backend `docker-compose.yml`.
 *
 * Docker is not available inside the worker container, so `docker compose
 * config` cannot be used here. This script instead parses the compose file
 * with a small YAML parser and asserts the invariants the task depends on:
 *
 *   - the file parses and declares the expected services
 *   - `backend` builds from `backend/Dockerfile.dev`
 *   - `db` uses a pgvector-enabled PostgreSQL image (single unified schema)
 *   - `backend` depends on `db` being healthy
 *   - `DATABASE_URL` points at the `db` service and the unified database
 *   - both services expose healthchecks and publish ports
 *   - the database data directory is a declared named volume
 *   - every `${VAR}` interpolation has a default
 *
 * Usage: node scripts/validate-compose.mjs [path/to/docker-compose.yml]
 */

import { readFileSync } from "node:fs";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const repoRoot = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const composePath = resolve(repoRoot, process.argv[2] ?? "docker-compose.yml");

const failures = [];
const checks = [];

/**
 * Record the outcome of a single assertion.
 *
 * @param {string} name Human-readable check name.
 * @param {() => string} fn Assertion body; returns a detail string.
 */
function check(name, fn) {
  try {
    const detail = fn();
    checks.push({ name, ok: true, detail });
  } catch (error) {
    checks.push({ name, ok: false, detail: error.message });
    failures.push(`${name}: ${error.message}`);
  }
}

/**
 * Throw unless `condition` is truthy.
 *
 * @param {unknown} condition Value to test.
 * @param {string} message Failure message.
 */
function assert(condition, message) {
  if (!condition) throw new Error(message);
}

/**
 * Minimal YAML parser sufficient for compose files.
 *
 * Supports block mappings, block sequences, flow sequences (`[a, b]`),
 * quoted/plain scalars, comments, and blank lines. Anchors, aliases and
 * multi-document streams are not supported; the compose file uses none of
 * them and the parser fails loudly if it meets one.
 *
 * @param {string} text YAML source.
 * @returns {unknown} Parsed document.
 */
function parseYaml(text) {
  const lines = text
    .split("\n")
    .map((raw, index) => ({ raw, index: index + 1 }))
    .filter(({ raw }) => {
      const trimmed = raw.trim();
      return trimmed !== "" && !trimmed.startsWith("#");
    })
    .map(({ raw, index }) => ({
      indent: raw.length - raw.trimStart().length,
      content: stripComment(raw.trim()),
      line: index,
    }));

  let cursor = 0;

  /** Parse the block (mapping or sequence) starting at `indent`. */
  function parseBlock(indent) {
    if (cursor >= lines.length) return null;
    const first = lines[cursor];
    if (first.indent < indent) return null;
    return first.content.startsWith("- ")
      ? parseSequence(first.indent)
      : parseMapping(first.indent);
  }

  /** Parse a block sequence whose `- ` markers sit at `indent`. */
  function parseSequence(indent) {
    const items = [];
    while (cursor < lines.length) {
      const line = lines[cursor];
      if (line.indent !== indent || !line.content.startsWith("- ")) break;
      cursor += 1;
      const rest = line.content.slice(2).trim();
      if (rest === "") {
        items.push(parseBlock(indent + 2));
      } else if (looksLikeMappingEntry(rest)) {
        // "- key: value" starts an inline mapping item.
        const [key, value] = splitKeyValue(rest);
        const item = {};
        item[key] = value === "" ? parseBlock(indent + 4) : parseScalar(value);
        while (
          cursor < lines.length &&
          lines[cursor].indent > indent &&
          !lines[cursor].content.startsWith("- ")
        ) {
          const nested = lines[cursor];
          const [nestedKey, nestedValue] = splitKeyValue(nested.content);
          cursor += 1;
          item[nestedKey] =
            nestedValue === ""
              ? parseBlock(nested.indent + 2)
              : parseScalar(nestedValue);
        }
        items.push(item);
      } else {
        items.push(parseScalar(rest));
      }
    }
    return items;
  }

  /** Parse a block mapping whose keys sit at `indent`. */
  function parseMapping(indent) {
    const map = {};
    while (cursor < lines.length) {
      const line = lines[cursor];
      if (line.indent !== indent || line.content.startsWith("- ")) break;
      const [key, value] = splitKeyValue(line.content);
      cursor += 1;
      if (value === "") {
        // A nested block may be indented by any amount greater than the
        // parent key; `parseBlock` reads the child's own indent.
        const next = lines[cursor];
        map[key] =
          next && next.indent > indent ? parseBlock(next.indent) : null;
      } else if (value.startsWith("[") && !value.endsWith("]")) {
        // Multi-line flow sequence, e.g. a healthcheck `test:` written as
        //   test:
        //     [
        //       "CMD-SHELL",
        //       "...",
        //     ]
        map[key] = parseFlowSequence(value);
      } else {
        map[key] = parseScalar(value);
      }
    }
    return map;
  }

  /** Consume lines until the flow sequence opened by `opening` is closed. */
  function parseFlowSequence(opening) {
    let buffer = opening;
    while (!buffer.trimEnd().endsWith("]")) {
      assert(cursor < lines.length, "unterminated flow sequence");
      buffer += ` ${lines[cursor].content}`;
      cursor += 1;
    }
    return parseScalar(buffer);
  }

  const document = parseBlock(0);
  assert(cursor === lines.length, `unparsed YAML at line ${lines[cursor]?.line}`);
  return document;
}

/**
 * Remove a trailing `# comment` that is not inside quotes.
 *
 * @param {string} text Single line of YAML.
 * @returns {string} Line without its comment.
 */
function stripComment(text) {
  let quote = null;
  for (let i = 0; i < text.length; i += 1) {
    const char = text[i];
    if (quote) {
      if (char === quote) quote = null;
    } else if (char === '"' || char === "'") {
      quote = char;
    } else if (char === "#" && (i === 0 || text[i - 1] === " ")) {
      return text.slice(0, i).trimEnd();
    }
  }
  return text;
}

/**
 * Does `text` look like the start of a `key: value` mapping entry?
 *
 * @param {string} text Trimmed line content.
 * @returns {boolean} True when it starts a mapping entry.
 */
function looksLikeMappingEntry(text) {
  return /^[A-Za-z0-9_.-]+:(\s|$)/.test(text);
}

/**
 * Split `key: value` into its two parts.
 *
 * @param {string} text Trimmed line content.
 * @returns {[string, string]} Key and raw value.
 */
function splitKeyValue(text) {
  const match = /^([A-Za-z0-9_.-]+):\s*(.*)$/.exec(text);
  assert(match, `expected "key: value", got: ${text}`);
  return [match[1], match[2]];
}

/**
 * Parse a scalar or flow sequence.
 *
 * @param {string} text Raw scalar text.
 * @returns {unknown} Parsed value.
 */
function parseScalar(text) {
  const value = text.trim();
  if (value.startsWith("[") && value.endsWith("]")) {
    const inner = value.slice(1, -1).trim();
    return inner === "" ? [] : inner.split(",").map((part) => parseScalar(part));
  }
  if (
    (value.startsWith('"') && value.endsWith('"')) ||
    (value.startsWith("'") && value.endsWith("'"))
  ) {
    return value.slice(1, -1);
  }
  if (value === "true") return true;
  if (value === "false") return false;
  return value;
}

// ---------------------------------------------------------------------------
// Load inputs
// ---------------------------------------------------------------------------
const composeText = readFileSync(composePath, "utf8");

let compose;
check("docker-compose.yml parses as YAML", () => {
  compose = parseYaml(composeText);
  assert(compose && typeof compose === "object", "document is not a mapping");
  return `${Object.keys(compose).length} top-level keys`;
});

const services = compose?.services ?? {};

check("declares backend and db services", () => {
  assert(services.backend, "missing `backend` service");
  assert(services.db, "missing `db` service");
  return Object.keys(services).join(", ");
});

check("backend builds from backend/Dockerfile.dev", () => {
  const build = services.backend?.build;
  assert(build, "backend has no `build` section");
  assert(
    build.context === "./backend",
    `unexpected build context: ${build.context}`,
  );
  assert(
    build.dockerfile === "Dockerfile.dev",
    `unexpected dockerfile: ${build.dockerfile}`,
  );
  return `${build.context}/${build.dockerfile}`;
});

check("db uses a pgvector-enabled PostgreSQL image", () => {
  const image = services.db?.image ?? "";
  assert(/pgvector/.test(image), `db image is not pgvector-enabled: ${image}`);
  assert(/pg1[5-9]/.test(image), `db image is not PostgreSQL 15+: ${image}`);
  return image;
});

check("backend depends on a healthy db", () => {
  const dependsOn = services.backend?.depends_on;
  assert(dependsOn, "backend has no `depends_on`");
  assert(dependsOn.db, "backend does not depend on `db`");
  assert(
    dependsOn.db.condition === "service_healthy",
    `expected condition service_healthy, got ${dependsOn.db.condition}`,
  );
  return "db: service_healthy";
});

check("db healthcheck uses pg_isready", () => {
  const test = services.db?.healthcheck?.test;
  assert(Array.isArray(test), "db healthcheck test is not a list");
  assert(
    test.join(" ").includes("pg_isready"),
    "db healthcheck does not call pg_isready",
  );
  return test.join(" ");
});

check("backend healthcheck probes /health", () => {
  const test = services.backend?.healthcheck?.test;
  assert(Array.isArray(test), "backend healthcheck test is not a list");
  assert(
    test.join(" ").includes("/health"),
    "backend healthcheck does not probe /health",
  );
  return test.join(" ");
});

check("DATABASE_URL targets the db service and unified database", () => {
  const url = services.backend?.environment?.DATABASE_URL;
  assert(url, "backend has no DATABASE_URL");
  assert(/@db:5432\//.test(url), `DATABASE_URL does not point at db:5432: ${url}`);
  assert(
    /\$\{POSTGRES_DB:-vote_social\}/.test(url),
    "DATABASE_URL does not use the POSTGRES_DB variable",
  );
  return url;
});

check("backend publishes the API port", () => {
  const ports = services.backend?.ports;
  assert(Array.isArray(ports) && ports.length > 0, "backend publishes no ports");
  assert(
    ports.some((port) => String(port).endsWith(":8080")),
    `no mapping to container port 8080: ${ports.join(", ")}`,
  );
  return ports.join(", ");
});

check("db publishes the PostgreSQL port", () => {
  const ports = services.db?.ports;
  assert(Array.isArray(ports) && ports.length > 0, "db publishes no ports");
  assert(
    ports.some((port) => String(port).endsWith(":5432")),
    `no mapping to container port 5432: ${ports.join(", ")}`,
  );
  return ports.join(", ");
});

check("db persists data in a declared named volume", () => {
  const volumes = services.db?.volumes;
  assert(Array.isArray(volumes), "db has no volumes");
  const dataMount = volumes.find((volume) =>
    String(volume).includes("/var/lib/postgresql/data"),
  );
  assert(dataMount, "db does not mount /var/lib/postgresql/data");
  const volumeName = String(dataMount).split(":")[0];
  assert(
    compose.volumes && compose.volumes[volumeName] !== undefined,
    `volume ${volumeName} is not declared in the top-level volumes section`,
  );
  return String(dataMount);
});

check("backend bind-mounts the source tree", () => {
  const volumes = services.backend?.volumes ?? [];
  assert(
    volumes.some((volume) => String(volume).startsWith("./backend:/app")),
    "backend does not bind-mount ./backend at /app",
  );
  return "./backend:/app";
});

check("every ${VAR} interpolation has a default", () => {
  // Only inspect the YAML body: comments legitimately mention `${VAR}` when
  // explaining the interpolation convention.
  const body = composeText
    .split("\n")
    .filter((line) => !line.trim().startsWith("#"))
    .join("\n");
  const referenced = [
    ...body.matchAll(/\$\{([A-Z0-9_]+)(:?-([^}]*))?\}/g),
  ].map((match) => ({ name: match[1], hasDefault: match[2] !== undefined }));
  const undefaulted = referenced.filter((variable) => !variable.hasDefault);
  assert(
    undefaulted.length === 0,
    `variables without defaults: ${undefaulted
      .map((variable) => variable.name)
      .join(", ")}`,
  );
  return `${referenced.length} variables referenced`;
});

// ---------------------------------------------------------------------------
// Report
// ---------------------------------------------------------------------------
for (const { name, ok, detail } of checks) {
  console.log(`${ok ? "PASS" : "FAIL"}  ${name}${detail ? ` — ${detail}` : ""}`);
}

if (failures.length > 0) {
  console.error(`\n${failures.length} compose check(s) failed.`);
  process.exit(1);
}

console.log(`\nAll ${checks.length} compose checks passed.`);
