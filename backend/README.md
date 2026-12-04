# Vote Social — Rust Backend

Axum + SQLx + Apalis backend for Vote Social, backed by a **single unified
PostgreSQL schema** with the `pgvector` extension.

See [`../FEATURES.md`](../FEATURES.md) for the authoritative, user-perspective
feature list that the API and schema are derived from, and
[`../docs/API.md`](../docs/API.md) for the API specification (endpoints,
methods, and data structures) that translates that feature list into the HTTP
surface implemented here.

## Development container

The Rust toolchain lives in a Docker image so every contributor gets the same
compiler, formatter, linter, test runner, `sqlx-cli`, and `psql`.

### Build the image

```bash
docker build -f backend/Dockerfile.dev -t vote-social-backend-dev backend
```

To keep bind-mounted files owned by your host user:

```bash
docker build \
  --build-arg DEV_UID="$(id -u)" \
  --build-arg DEV_GID="$(id -g)" \
  -f backend/Dockerfile.dev \
  -t vote-social-backend-dev backend
```

### Run a shell in the container

```bash
docker run --rm -it \
  -v "$PWD/backend:/app" \
  -w /app \
  vote-social-backend-dev bash
```

### What's installed

| Tool | Purpose |
| --- | --- |
| `rustc` / `cargo` (pinned via `RUST_VERSION`) | Compiler and build tool |
| `rustfmt`, `clippy`, `rust-src` | Formatting, linting, std sources |
| `cargo-watch` | Hot reload during development |
| `cargo-nextest` | Faster test runner |
| `cargo-audit` | Dependency vulnerability scanning |
| `sqlx-cli` (rustls + postgres) | Migrations and offline query metadata |
| `psql` / `libpq-dev` | Inspecting the unified schema |
| `clang`, `lld`, `pkg-config`, `libssl-dev` | Native build dependencies |

### Common commands

```bash
cargo build
cargo test
cargo clippy --all-targets -- -D warnings
cargo fmt --check
sqlx migrate run          # applies migrations to the unified schema
```

## Configuration

| Variable | Required | Default | Description |
| --- | --- | --- | --- |
| `DATABASE_URL` | yes | — | Connection string for the unified PostgreSQL database |
| `BIND_ADDR` | no | `0.0.0.0:8080` | Address the HTTP server binds to |
| `RUST_LOG` | no | `info` | `tracing` filter directive |

## Endpoints

The full API surface is specified in [`../docs/API.md`](../docs/API.md). Only the
health/readiness endpoints are implemented so far; feature routes are added as
the API layer is built out from that specification.

| Method | Path | Description |
| --- | --- | --- |
| `GET` | `/health` | Liveness probe |
| `GET` | `/ready` | Readiness probe |

## Database schema

The schema is defined as versioned SQL migrations under
[`migrations/`](migrations/) and documented in
[`../docs/SCHEMA.md`](../docs/SCHEMA.md). Vote Social uses a **single unified
PostgreSQL schema**: relational data and `pgvector` embeddings live in one
database (see the pinned decision in `docs/SCHEMA.md`).

```bash
sqlx migrate run          # apply migrations to the unified schema
```

## Validating the API specification and schema

`docs/API.md` is machine-checked against `FEATURES.md` so the feature set stays
fully translated into endpoints, and the migrations are checked against both
documents so every persisted object exists:

```bash
node scripts/validate-api.mjs
node scripts/validate-features.mjs
node scripts/validate-schema.mjs
```
