# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Overview

This repository contains Bash helper scripts for database dump and restore operations:

- **pg.sh** - PostgreSQL dump/restore with namespace-based backup organization
- **mysql.sh** - MySQL dump/restore with workspace-based configuration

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

---

# mysql.sh

## Commands

```bash
# Workspace management
./mysql.sh workspace create <name>    # Create new workspace
./mysql.sh workspace list             # List all workspaces
./mysql.sh workspace use <name>       # Switch to workspace
./mysql.sh workspace info             # Show current workspace config
./mysql.sh workspace delete <name>    # Delete workspace (confirmation required)

# Database operations (require active workspace)
./mysql.sh dump [DB_NAME] [OUTFILE]   # Dump database
./mysql.sh restore <FILE> [DB_NAME]   # Restore database (requires typing "RESTORE MY DB")
./mysql.sh list                       # List backups
./mysql.sh check                      # Check database connection
./mysql.sh size [DB_NAME]             # Show database size
```

## Workspace Concept

Each workspace has its own isolated configuration:
```
.workspaces/
  production/
    .env              # Connection settings for production
    backups/          # Backup files for production
  staging/
    .env              # Connection settings for staging
    backups/          # Backup files for staging
```

## Configuration

Each workspace `.env` file contains:
- `DB_HOST`, `DB_PORT`, `DB_USER`, `DB_NAME`, `DB_PASSWORD`
- `DOCKER_CONTAINER` - optional, for restore via `docker exec`

## Key Behaviors

- Dumps use `mysqldump` with `--single-transaction --quick --compress --set-gtid-purged=OFF`
- Atomic dump writes via temp file to prevent partial files on interruption
- Restore supports both direct MySQL and Docker-based MySQL
- Password prompted interactively if `DB_PASSWORD` is empty

## Requirements

MySQL client tools (`mysql`, `mysqldump`), optionally Docker.
