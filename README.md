# pg.sh — Postgres dump & restore helper

Minimal Bash helper around `pg_dump` and `pg_restore` with sane defaults, safety prompts, and a simple `list` command to inspect backups.

> ⚠️ **Danger zone:** `restore` **drops and recreates** the target database and asks you to type `DELETE MY DB`. Be extra careful if you use tunnels (e.g., Cloud SQL Proxy) that bind to `localhost`.

---

## Features
- Custom-format dumps (`-Fc`) for fast, reliable restores
- Skips owners/privileges (`--no-owner --no-privileges`) to avoid role issues locally
- Atomic dump writes (prevents 0-byte files)
- `list` command: shows modified time, size, and archive health (OK/NO)
- Reads defaults from `.env` (optional)

---

## Requirements
- Bash
- PostgreSQL client tools 16.x (`pg_dump`, `pg_restore`, `psql`)
- `dropdb`, `createdb`

> If you see `unsupported version (1.16) in file header`, install/use Postgres **16** client tools.

---

## Install

### Clone
```bash
git clone https://github.com/carlos-labrador/pg-tool.git
cd pg-tool
chmod +x pg.sh

