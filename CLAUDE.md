# self-hosted-automation-stack

Docker Compose stack running **n8n + task-runners + Baserow + PostgreSQL + Caddy** (plus an optional **Redis** profile) on a single VPS (public OSS repo). Only Caddy exposes 80/443.

## Commands

Prefer `make <target>` (see the `Makefile`). `make test` (boots dev stack, curls both health endpoints) is the real smoke test; `backup-test` needs a running stack; `restore TIMESTAMP=20260823_140000`.

## Architecture notes

- **Don't use `docker compose up --wait`** for boot verification: it fails permanently on the first "unhealthy" transition, and Baserow's first-boot migration briefly reports unhealthy under CI contention. Use `scripts/wait-for-healthy.sh <service...>` (polls `docker inspect`, fails only on a genuine timeout); used by `validate.yml`, `backup-drill.yml`, `scripts/backup-drill.sh`, `make test`.
- CI runs validate, weekly Trivy and a weekly backup drill (`scripts/backup-drill.sh`, shared with `make backup-test`). No Dependabot: bump image tags and Action SHAs by hand.
- **Third-party GitHub Actions are pinned by commit SHA, not tag** (tags are mutable; `aquasecurity/trivy-action` had 75 of 76 tags force-pushed with malware in March 2026). Re-resolve the current SHA when adding one; don't copy an old one.
- **Container hardening:** every service has `no-new-privileges`; Caddy/n8n/task-runners/Postgres/Redis have `cap_drop: [ALL]` plus only the caps each needs. **Baserow is deliberately not capability-dropped** (its all-in-one supervisor's root requirements are unconfirmed): don't add `cap_drop` there without verifying on a live container (`docs/troubleshooting.md` § Container Won't Start After a Capability Change).
- `docs/adr/` holds architecture decision records: add one for a similarly consequential choice, not for routine changes.

## Validation

Before committing compose or script changes (mirrors CI). Never overwrite or delete `.env`: it holds the live `N8N_ENCRYPTION_KEY`.

```bash
docker compose --env-file .env.example config --quiet \
  && docker compose --env-file .env.example --profile redis config --quiet \
  && docker compose --env-file .env.example -f docker-compose.yml -f docker-compose.dev.yml config --quiet
shellcheck --severity=error scripts/*.sh
```

Runtime behaviour is verified only by `make test` (needs a local Docker daemon) or the `validate.yml` smoke-test job on a pushed branch; don't claim it verified without one actually running.

## Critical constraints

- `N8N_ENCRYPTION_KEY` (generated once by `setup.sh`, `openssl rand -hex 32`), `N8N_RUNNERS_AUTH_TOKEN`, and `BASEROW_SECRET_KEY` (Django): **never change `N8N_ENCRYPTION_KEY` after first run**; it breaks all stored n8n credentials. `.env.example` ships them blank by design: anything booting from it directly (CI, quick local test) must generate real values first, or Baserow's Django backend / n8n task runners won't start (see "Prepare .env" in `validate.yml`).
- `POSTGRES_DB` is only the default DB created at init; **neither app creates its own database on connect**. `postgres-init/init-app-databases.sh` creates `N8N_DB_NAME` and `BASEROW_DB_NAME`, and runs only against an empty `postgres_data` volume; an older volume needs them created manually (`docs/troubleshooting.md` § Can't Connect to PostgreSQL).
- `backup.sh` detects volume names dynamically via `docker compose config` (needs `.env`). It backs up `n8n_data`, `baserow_data`, `postgres_data` only; `caddy_data`/`caddy_config` are excluded on purpose (certs are re-issuable).
- n8n and Baserow start only after Postgres passes `pg_isready`: if either fails, check `docker compose ps postgres` first.
- `setup.sh` uses a `sed_inplace()` helper (macOS vs Linux `sed -i`); any addition writing to `.env` must use it.
