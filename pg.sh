#!/usr/bin/env bash
set -euo pipefail

# --- Load .env if present (DB_HOST, DB_PORT, DB_USER, DB_NAME, DB_PASSWORD) ---
if [[ -f .env ]]; then
  # shellcheck disable=SC2046
  export $(grep -E '^(DB_HOST|DB_PORT|DB_USER|DB_NAME|DB_PASSWORD)=' .env | xargs -d '\n')
fi

# --- Defaults ---
DB_HOST="${DB_HOST:-localhost}"
DB_PORT="${DB_PORT:-5432}"
DB_USER="${DB_USER:-root}"
DB_NAME="${DB_NAME:-test}"
DB_PASSWORD="${DB_PASSWORD:-}"  # prompt if empty
NAMESPACE="${NAMESPACE:-default}" # client namespace
BK_DIR="${BK_DIR:-.backup}/${NAMESPACE}"  # where to read/write backups

ask_pass() {
  if [[ -z "${DB_PASSWORD}" ]]; then
    read -r -s -p "Password for user ${DB_USER}: " DB_PASSWORD; echo
  fi
  export PGPASSWORD="${DB_PASSWORD}"
}

dump_db() {
  # Args: [USER] [DB] [OUTFILE] [HOST] [PORT]
  DB_USER="${1:-$DB_USER}"
  DB_NAME="${2:-$DB_NAME}"
  OUT="${3:-dump-$(date +%Y%m%d%H%M%S).pgdump}"   # include seconds
  DB_HOST="${4:-$DB_HOST}"
  DB_PORT="${5:-$DB_PORT}"

  mkdir -p "$BK_DIR"
  local TMP="${BK_DIR}/.${OUT}.tmp"
  local DEST="${BK_DIR}/${OUT}"

  echo "About to dump:"
  echo "  Host: ${DB_HOST}  Port: ${DB_PORT}"
  echo "  User: ${DB_USER}  DB: ${DB_NAME}"
  echo "  Out : ${DEST}"
  read -r -p "Proceed? [y/N]: " ans
  [[ "$ans" =~ ^[Yy]$ ]] || { echo "Aborted."; exit 1; }

  ask_pass
  # write atomically to avoid 0B files on interruption
  pg_dump -h "$DB_HOST" -p "$DB_PORT" -U "$DB_USER" -d "$DB_NAME" \
    -Fc --no-owner --no-privileges -f "$TMP"
  mv -f "$TMP" "$DEST"

  echo "✔ Dump complete → $DEST"
}

restore_db() {
  # Args: <FILE> [USER] [DB] [HOST] [PORT]
  local FILE_INPUT="${1:-}"

  if [[ -z "$FILE_INPUT" ]]; then
    echo "
  Usage:
    ./pg.sh restore <FILE> [USER] [DB] [HOST] [PORT]

  Description:
    Restores a PostgreSQL database from a backup file.
    Values USER, DB, HOST, PORT are taken from .env or defaults if not provided.

  Examples:
    ./pg.sh restore dump-123.pgdump
    ./pg.sh restore /path/to/backup.pgdump myuser mydb localhost 5432
    "
    exit 1
  fi

  # Resolve to BK_DIR if only a filename is given
  if [[ "$FILE_INPUT" == */* ]]; then
    FILE="$FILE_INPUT"   # path already includes a directory
  else
    FILE="${BK_DIR}/${FILE_INPUT}"
  fi

  [[ -f "$FILE" ]] || { echo "File not found: $FILE"; exit 1; }

  DB_USER="${2:-$DB_USER}"
  DB_NAME="${3:-$DB_NAME}"
  DB_HOST="${4:-$DB_HOST}"
  DB_PORT="${5:-$DB_PORT}"

  echo
  echo "======================================================"
  echo "⚠  DANGER: This will DROP and RECREATE database: $DB_NAME"
  echo "Host: $DB_HOST  Port: $DB_PORT  User: $DB_USER"
  echo "File: $FILE"
  echo "If this host is a tunnel to PRODUCTION, STOP now."
  echo "======================================================"
  echo
  read -r -p "Type EXACTLY 'DELETE MY DB' to continue: " CONFIRM_TEXT
  [[ "$CONFIRM_TEXT" == "DELETE MY DB" ]] || { echo "Aborted."; exit 1; }

  ask_pass

  echo "→ Validating archive..."
  pg_restore -l "$FILE" >/dev/null

  echo "→ Dropping & creating '$DB_NAME'..."
  dropdb --if-exists -h "$DB_HOST" -p "$DB_PORT" -U "$DB_USER" "$DB_NAME"
  createdb -h "$DB_HOST" -p "$DB_PORT" -U "$DB_USER" "$DB_NAME"

  echo "→ Restoring..."
  pg_restore -h "$DB_HOST" -p "$DB_PORT" -U "$DB_USER" -d "$DB_NAME" \
    --clean --if-exists --no-owner --no-privileges "$FILE"

  echo "✔ Restore complete."
}

check_db_connection() {
  # Args: [HOST] [PORT] [USER] [DB]
  local DB_HOST="${1:-localhost}"
  local DB_PORT="${2:-5432}"
  local DB_USER="${3:-postgres}"
  local DB_NAME="${4:-postgres}"

  echo "Checking connection to PostgreSQL ($DB_USER@$DB_HOST:$DB_PORT)..."

  if pg_isready -h "$DB_HOST" -p "$DB_PORT" -U "$DB_USER" >/dev/null 2>&1; then
    echo "✔ Database connection OK"
    return 0
  else
    echo "✖ Unable to connect to PostgreSQL at $DB_HOST:$DB_PORT"
    echo "  → Check that the server is running and accepting connections."
    return 1
  fi
}

create_db() {
  # Args: [USER] [DB] [HOST] [PORT]
  local DB_USER="${1:-$DB_USER}"
  local DB_NAME="${2:-$DB_NAME}"
  local DB_HOST="${3:-$DB_HOST}"
  local DB_PORT="${4:-$DB_PORT}"

  # Check if database already exists
  ask_pass
  local db_exists
  db_exists=$(psql -h "$DB_HOST" -p "$DB_PORT" -U "$DB_USER" -d postgres -tAc \
    "SELECT 1 FROM pg_database WHERE datname='$DB_NAME'" 2>/dev/null || echo "")

  echo
  echo "┌──────────────────────────────────────────────────────┐"
  echo "│             CREATE NEW DATABASE                      │"
  echo "├──────────────────────────────────────────────────────┤"
  printf "│  %-12s %-39s │\n" "Host:" "$DB_HOST"
  printf "│  %-12s %-39s │\n" "Port:" "$DB_PORT"
  printf "│  %-12s %-39s │\n" "User:" "$DB_USER"
  printf "│  %-12s %-39s │\n" "Database:" "$DB_NAME"
  echo "├──────────────────────────────────────────────────────┤"
  if [[ "$db_exists" == "1" ]]; then
    echo "│  ⚠  WARNING: Database '$DB_NAME' already exists!"
    printf "│  %-50s │\n" ""
  fi
  echo "│  This will create an empty PostgreSQL database.      │"
  echo "└──────────────────────────────────────────────────────┘"
  echo

  if [[ "$db_exists" == "1" ]]; then
    echo "✖ Aborted: Database '$DB_NAME' already exists."
    exit 1
  fi

  read -r -p "Create database '$DB_NAME'? [y/N]: " ans
  [[ "$ans" =~ ^[Yy]$ ]] || { echo "Aborted."; exit 1; }

  echo "→ Creating database '$DB_NAME'..."
  createdb -h "$DB_HOST" -p "$DB_PORT" -U "$DB_USER" "$DB_NAME"

  echo "✔ Database '$DB_NAME' created successfully."
}

list_backups() {
  # Lists backups in BK_DIR newest→oldest with size, mtime, and a quick health check.
  shopt -s nullglob
  local files=("${BK_DIR}"/dump-*.pgdump)
  if (( ${#files[@]} == 0 )); then
    echo "No backups found in ${BK_DIR}"
    exit 0
  fi

  # GNU coreutils
  printf "%-20s  %-8s  %-5s  %s\n" "Modified" "Size" "OK?" "File"
  for f in $(ls -1t "${BK_DIR}"/dump-*.pgdump); do
    # mtime & size (GNU stat on Fedora)
    mtime=$(stat -c '%y' "$f" | cut -d'.' -f1)      # 2025-09-20 10:56:00
    size=$(du -h "$f" | awk '{print $1}')
    if [[ ! -s "$f" ]]; then
      ok="NO"
    else
      if pg_restore -l "$f" >/dev/null 2>&1; then ok="YES"; else ok="NO"; fi
    fi
    printf "%-20s  %-8s  %-5s  %s\n" "$mtime" "$size" "$ok" "$f"
  done
}

case "${1:-}" in
  dump)
    shift || true
    dump_db "${1:-}" "${2:-}" "${3:-}" "${4:-}" "${5:-}"
    ;;
  restore)
    shift || true
    restore_db "${1:-}" "${2:-}" "${3:-}" "${4:-}" "${5:-}"
    ;;
  check)
    shift || true
    check_db_connection "${1:-$DB_HOST}" "${2:-$DB_PORT}" "${3:-$DB_USER}" "${4:-$DB_NAME}"
    ;;
  list|ls)
    list_backups
    ;;
  create)
    shift || true
    create_db "${1:-}" "${2:-}" "${3:-}" "${4:-}"
    ;;
  *)
    cat <<EOF
Usage:
  ./pg.sh dump    [USER] [DB] [OUTFILE] [HOST] [PORT]
  ./pg.sh restore <FILE> [USER] [DB] [HOST] [PORT]
  ./pg.sh create  [USER] [DB] [HOST] [PORT]
  ./pg.sh check   [HOST] [PORT] [USER] [DB]
  ./pg.sh list

Defaults (from .env or hardcoded):
  DB_HOST=${DB_HOST}  DB_PORT=${DB_PORT}
  DB_USER=${DB_USER}  DB_NAME=${DB_NAME}
  BK_DIR=${BK_DIR}    (directory to read/write backups)
EOF
    exit 1
    ;;
esac