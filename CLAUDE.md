# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Overview

pg_tool is a Bash helper script for PostgreSQL dump and restore operations. It wraps `pg_dump` and `pg_restore` with safety prompts, atomic writes, and namespace-based backup organization.

## Commands

```bash
# Dump database (interactive confirmation required)
./pg.sh dump [USER] [DB] [OUTFILE] [HOST] [PORT]

# Restore database (requires typing "DELETE MY DB" - drops and recreates DB)
./pg.sh restore <FILE> [USER] [DB] [HOST] [PORT]

# List backups with health check
./pg.sh list

# Check database connection
./pg.sh check [HOST] [PORT] [USER] [DB]
```

## Configuration

Database connection configured via `.env` file (see `.env.example`):
- `DB_HOST`, `DB_PORT`, `DB_USER`, `DB_NAME`, `DB_PASSWORD`
- `NAMESPACE` - organizes backups into subdirectories (default: "default")
- `BK_DIR` - backup directory (default: `.backup/${NAMESPACE}`)

## Key Behaviors

- Dumps use custom format (`-Fc`) with `--no-owner --no-privileges`
- Atomic dump writes via temp file to prevent 0-byte files on interruption
- Restore validates archive before dropping database
- Password prompted interactively if `DB_PASSWORD` is empty

## Requirements

PostgreSQL 16.x client tools (`pg_dump`, `pg_restore`, `psql`, `dropdb`, `createdb`).
