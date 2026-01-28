#!/usr/bin/env bash
set -euo pipefail

# ============================================================================
# mysql.sh - MySQL dump/restore with workspace support
# ============================================================================
# Each workspace has its own .env file and backup directory.
# Workspaces are stored in .workspaces/<name>/
# ============================================================================

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORKSPACES_DIR="${SCRIPT_DIR}/.workspaces"
CURRENT_WORKSPACE_FILE="${SCRIPT_DIR}/.current_workspace"
SHARED_BACKUP_DIR="${SCRIPT_DIR}/.backups"

# --- Workspace functions ---
get_current_workspace() {
  if [[ -f "$CURRENT_WORKSPACE_FILE" ]]; then
    cat "$CURRENT_WORKSPACE_FILE"
  else
    echo ""
  fi
}

get_workspace_dir() {
  local ws="${1:-$(get_current_workspace)}"
  if [[ -z "$ws" ]]; then
    echo ""
  else
    echo "${WORKSPACES_DIR}/${ws}"
  fi
}

load_workspace_env() {
  local ws_dir
  ws_dir="$(get_workspace_dir)"

  if [[ -z "$ws_dir" ]]; then
    echo "No workspace selected. Use: ./mysql.sh workspace use <name>"
    echo "Or create one with: ./mysql.sh workspace create <name>"
    exit 1
  fi

  if [[ ! -d "$ws_dir" ]]; then
    echo "Workspace directory not found: $ws_dir"
    exit 1
  fi

  local env_file="${ws_dir}/.env"
  if [[ -f "$env_file" ]]; then
    # shellcheck disable=SC2046
    export $(grep -E '^(DB_HOST|DB_PORT|DB_USER|DB_NAME|DB_PASSWORD|DOCKER_CONTAINER)=' "$env_file" 2>/dev/null | xargs -d '\n')
  fi

  # Use shared backup directory (not per-workspace)
  BK_DIR="${SHARED_BACKUP_DIR}"
  mkdir -p "$BK_DIR"
}

workspace_create() {
  local name="${1:-}"
  if [[ -z "$name" ]]; then
    echo "Usage: ./mysql.sh workspace create <name>"
    exit 1
  fi

  # Validate workspace name (alphanumeric, dash, underscore only)
  if [[ ! "$name" =~ ^[a-zA-Z0-9_-]+$ ]]; then
    echo "Invalid workspace name. Use only alphanumeric, dash, underscore."
    exit 1
  fi

  local ws_dir="${WORKSPACES_DIR}/${name}"
  if [[ -d "$ws_dir" ]]; then
    echo "Workspace '$name' already exists."
    exit 1
  fi

  mkdir -p "${ws_dir}"

  cat > "${ws_dir}/.env" <<'ENVEOF'
# MySQL Connection Settings
# Workspace = connection profile only; backups are shared in .backups/
DB_HOST=localhost
DB_PORT=3306
DB_USER=root
DB_NAME=mydb
DB_PASSWORD=

# Optional: Docker container name for restore via docker exec
# Leave empty for direct mysql connection
DOCKER_CONTAINER=
ENVEOF

  echo "Created workspace: $name"
  echo "  Config: ${ws_dir}/.env"
  echo "  Backups: ${SHARED_BACKUP_DIR}/ (shared)"
  echo
  echo "To use this workspace: ./mysql.sh workspace use $name"
}

workspace_list() {
  local current
  current="$(get_current_workspace)"

  if [[ ! -d "$WORKSPACES_DIR" ]]; then
    echo "No workspaces found. Create one with: ./mysql.sh workspace create <name>"
    return
  fi

  echo "Workspaces (connection profiles):"
  echo
  for ws_dir in "$WORKSPACES_DIR"/*/; do
    [[ -d "$ws_dir" ]] || continue
    local ws_name
    ws_name="$(basename "$ws_dir")"
    local marker=" "
    if [[ "$ws_name" == "$current" ]]; then
      marker="*"
    fi

    # Show DB_HOST from .env
    local db_host="<not configured>"
    if [[ -f "${ws_dir}/.env" ]]; then
      db_host=$(grep -E '^DB_HOST=' "${ws_dir}/.env" 2>/dev/null | cut -d= -f2 | head -1)
      [[ -z "$db_host" ]] && db_host="<not set>"
    fi

    printf "  %s %-20s -> %s\n" "$marker" "$ws_name" "$db_host"
  done
  echo
  echo "* = current workspace"
  echo "Backups: ${SHARED_BACKUP_DIR}/ (shared by all workspaces)"
}

workspace_use() {
  local name="${1:-}"
  if [[ -z "$name" ]]; then
    echo "Usage: ./mysql.sh workspace use <name>"
    exit 1
  fi

  local ws_dir="${WORKSPACES_DIR}/${name}"
  if [[ ! -d "$ws_dir" ]]; then
    echo "Workspace '$name' does not exist."
    echo "Create it with: ./mysql.sh workspace create $name"
    exit 1
  fi

  echo "$name" > "$CURRENT_WORKSPACE_FILE"
  echo "Switched to workspace: $name"
  echo "  Config: ${ws_dir}/.env"
  echo "  Backups: ${SHARED_BACKUP_DIR}/ (shared)"
}

workspace_info() {
  local current
  current="$(get_current_workspace)"

  if [[ -z "$current" ]]; then
    echo "No workspace selected."
    exit 1
  fi

  local ws_dir="${WORKSPACES_DIR}/${current}"
  echo "Current workspace: $current"
  echo "  Config: ${ws_dir}/.env"
  echo "  Backups: ${SHARED_BACKUP_DIR}/ (shared)"
  echo
  echo "Configuration:"
  if [[ -f "${ws_dir}/.env" ]]; then
    grep -v '^#' "${ws_dir}/.env" | grep -v '^$' | sed 's/^/  /'
  fi
}

workspace_delete() {
  local name="${1:-}"
  if [[ -z "$name" ]]; then
    echo "Usage: ./mysql.sh workspace delete <name>"
    exit 1
  fi

  local ws_dir="${WORKSPACES_DIR}/${name}"
  if [[ ! -d "$ws_dir" ]]; then
    echo "Workspace '$name' does not exist."
    exit 1
  fi

  echo "About to delete workspace: $name"
  echo "  Directory: $ws_dir"
  echo "  (Shared backups in ${SHARED_BACKUP_DIR}/ will NOT be deleted)"
  echo
  read -r -p "Type EXACTLY 'DELETE WORKSPACE' to confirm: " confirm
  [[ "$confirm" == "DELETE WORKSPACE" ]] || { echo "Aborted."; exit 1; }

  rm -rf "$ws_dir"

  # Clear current if deleted
  if [[ "$(get_current_workspace)" == "$name" ]]; then
    rm -f "$CURRENT_WORKSPACE_FILE"
  fi

  echo "Deleted workspace: $name"
}

# --- Database defaults ---
DB_HOST="${DB_HOST:-localhost}"
DB_PORT="${DB_PORT:-3306}"
DB_USER="${DB_USER:-root}"
DB_NAME="${DB_NAME:-}"
DB_PASSWORD="${DB_PASSWORD:-}"
DOCKER_CONTAINER="${DOCKER_CONTAINER:-}"
BK_DIR="${BK_DIR:-.backup}"

ask_pass() {
  if [[ -z "${DB_PASSWORD}" ]]; then
    read -r -s -p "Password for user ${DB_USER}: " DB_PASSWORD; echo
  fi
  export MYSQL_PWD="${DB_PASSWORD}"
}

dump_db() {
  load_workspace_env

  # Optional overrides
  DB_NAME="${1:-$DB_NAME}"
  local OUT="${2:-backup_$(date +%Y%m%d_%H%M%S).sql}"

  if [[ -z "$DB_NAME" ]]; then
    echo "Error: DB_NAME is required. Set it in workspace .env or pass as argument."
    exit 1
  fi

  local TMP="${BK_DIR}/.${OUT}.tmp"
  local DEST="${BK_DIR}/${OUT}"

  echo "About to dump MySQL database:"
  echo "  Workspace: $(get_current_workspace)"
  echo "  Host: ${DB_HOST}:${DB_PORT}"
  echo "  User: ${DB_USER}"
  echo "  Database: ${DB_NAME}"
  echo "  Output: ${DEST}"
  echo
  read -r -p "Proceed? [y/N]: " ans
  [[ "$ans" =~ ^[Yy]$ ]] || { echo "Aborted."; exit 1; }

  ask_pass

  echo "-> Dumping database..."

  # Atomic write via temp file
  # Use pv for progress if available, otherwise plain redirect
  # --complete-insert: includes column names, fixes restore issues with generated/computed columns
  if command -v pv >/dev/null 2>&1; then
    mysqldump -h "$DB_HOST" -P "$DB_PORT" -u "$DB_USER" \
      --single-transaction \
      --quick \
      --compress \
      --complete-insert \
      "$DB_NAME" | pv > "$TMP"
  else
    mysqldump -h "$DB_HOST" -P "$DB_PORT" -u "$DB_USER" \
      --single-transaction \
      --quick \
      --compress \
      --complete-insert \
      "$DB_NAME" > "$TMP"
  fi

  mv -f "$TMP" "$DEST"

  local size
  size=$(du -h "$DEST" | awk '{print $1}')
  echo "Done: $DEST ($size)"
}

restore_db() {
  load_workspace_env

  local FILE_INPUT="${1:-}"

  if [[ -z "$FILE_INPUT" ]]; then
    cat <<EOF
Usage: ./mysql.sh restore <FILE> [DB_NAME]

Restores a MySQL database from a SQL backup file.

Examples:
  ./mysql.sh restore backup_20260122.sql
  ./mysql.sh restore backup_20260122.sql mydb
  ./mysql.sh restore /path/to/backup.sql

Note: If DOCKER_CONTAINER is set in workspace .env, restore runs via docker exec.
EOF
    exit 1
  fi

  # Resolve to BK_DIR if only a filename is given
  local FILE
  if [[ "$FILE_INPUT" == */* ]]; then
    FILE="$FILE_INPUT"
  else
    FILE="${BK_DIR}/${FILE_INPUT}"
  fi

  [[ -f "$FILE" ]] || { echo "File not found: $FILE"; exit 1; }

  DB_NAME="${2:-$DB_NAME}"

  if [[ -z "$DB_NAME" ]]; then
    echo "Error: DB_NAME is required. Set it in workspace .env or pass as argument."
    exit 1
  fi

  local file_size
  file_size=$(du -h "$FILE" | awk '{print $1}')

  echo
  echo "======================================================"
  echo "  RESTORE DATABASE"
  echo "======================================================"
  echo "  Workspace: $(get_current_workspace)"
  echo "  Host: ${DB_HOST}:${DB_PORT}"
  echo "  User: ${DB_USER}"
  echo "  Database: ${DB_NAME}"
  echo "  File: $FILE ($file_size)"
  if [[ -n "$DOCKER_CONTAINER" ]]; then
    echo "  Mode: Docker (container: $DOCKER_CONTAINER)"
  else
    echo "  Mode: Direct MySQL connection"
  fi
  echo "======================================================"
  echo
  echo "Do you want to DROP the existing database first?"
  echo "  [y] Yes - Drop and recreate (clean restore)"
  echo "  [n] No  - Import into existing database (may conflict)"
  echo
  read -r -p "Drop database first? [y/N]: " DROP_FIRST

  ask_pass

  if [[ "$DROP_FIRST" =~ ^[Yy]$ ]]; then
    echo
    echo "WARNING: This will DELETE all data in '$DB_NAME'"
    read -r -p "Type the database name '$DB_NAME' to confirm: " CONFIRM_NAME
    [[ "$CONFIRM_NAME" == "$DB_NAME" ]] || { echo "Aborted. Name did not match."; exit 1; }

    echo "-> Dropping and recreating database '$DB_NAME'..."

    if [[ -n "$DOCKER_CONTAINER" ]]; then
      docker exec -i "$DOCKER_CONTAINER" mysql \
        -u"$DB_USER" -p"$DB_PASSWORD" \
        -e "DROP DATABASE IF EXISTS \`$DB_NAME\`; CREATE DATABASE \`$DB_NAME\`;"
    else
      mysql -h "$DB_HOST" -P "$DB_PORT" -u "$DB_USER" \
        -e "DROP DATABASE IF EXISTS \`$DB_NAME\`; CREATE DATABASE \`$DB_NAME\`;"
    fi
  fi

  echo "-> Restoring from backup..."

  if [[ -n "$DOCKER_CONTAINER" ]]; then
    if command -v pv >/dev/null 2>&1; then
      pv "$FILE" | docker exec -i "$DOCKER_CONTAINER" mysql \
        -u"$DB_USER" -p"$DB_PASSWORD" "$DB_NAME"
    else
      docker exec -i "$DOCKER_CONTAINER" mysql \
        -u"$DB_USER" -p"$DB_PASSWORD" "$DB_NAME" < "$FILE"
    fi
  else
    if command -v pv >/dev/null 2>&1; then
      pv "$FILE" | mysql -h "$DB_HOST" -P "$DB_PORT" -u "$DB_USER" "$DB_NAME"
    else
      mysql -h "$DB_HOST" -P "$DB_PORT" -u "$DB_USER" "$DB_NAME" < "$FILE"
    fi
  fi

  echo "Restore complete."
}

drop_db() {
  load_workspace_env

  DB_NAME="${1:-$DB_NAME}"

  if [[ -z "$DB_NAME" ]]; then
    echo "Error: DB_NAME is required. Set it in workspace .env or pass as argument."
    exit 1
  fi

  echo
  echo "!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!"
  echo "!!                                                          !!"
  echo "!!                    EXTREME DANGER                        !!"
  echo "!!                                                          !!"
  echo "!!  YOU ARE ABOUT TO PERMANENTLY DELETE A DATABASE          !!"
  echo "!!  ALL DATA WILL BE LOST AND CANNOT BE RECOVERED           !!"
  echo "!!                                                          !!"
  echo "!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!"
  echo
  echo "  Workspace: $(get_current_workspace)"
  echo "  Host: ${DB_HOST}:${DB_PORT}"
  echo "  User: ${DB_USER}"
  echo "  Database: ${DB_NAME}"
  if [[ -n "$DOCKER_CONTAINER" ]]; then
    echo "  Mode: Docker (container: $DOCKER_CONTAINER)"
  else
    echo "  Mode: Direct MySQL connection"
  fi
  echo
  echo "!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!"
  echo

  read -r -p "Type the database name '$DB_NAME' to confirm: " CONFIRM_NAME
  [[ "$CONFIRM_NAME" == "$DB_NAME" ]] || { echo "Aborted. Name did not match."; exit 1; }

  echo
  read -r -p "Type EXACTLY 'YES DELETE EVERYTHING' to proceed: " CONFIRM_TEXT
  [[ "$CONFIRM_TEXT" == "YES DELETE EVERYTHING" ]] || { echo "Aborted."; exit 1; }

  ask_pass

  echo
  echo "-> Dropping database '$DB_NAME'..."

  if [[ -n "$DOCKER_CONTAINER" ]]; then
    docker exec -i "$DOCKER_CONTAINER" mysql \
      -u"$DB_USER" -p"$DB_PASSWORD" \
      -e "DROP DATABASE IF EXISTS \`$DB_NAME\`;"
  else
    mysql -h "$DB_HOST" -P "$DB_PORT" -u "$DB_USER" \
      -e "DROP DATABASE IF EXISTS \`$DB_NAME\`;"
  fi

  echo "Database '$DB_NAME' has been dropped."
}

create_db() {
  load_workspace_env

  DB_NAME="${1:-$DB_NAME}"

  if [[ -z "$DB_NAME" ]]; then
    echo "Error: DB_NAME is required. Set it in workspace .env or pass as argument."
    exit 1
  fi

  echo "About to create database:"
  echo "  Workspace: $(get_current_workspace)"
  echo "  Host: ${DB_HOST}:${DB_PORT}"
  echo "  User: ${DB_USER}"
  echo "  Database: ${DB_NAME}"
  if [[ -n "$DOCKER_CONTAINER" ]]; then
    echo "  Mode: Docker (container: $DOCKER_CONTAINER)"
  else
    echo "  Mode: Direct MySQL connection"
  fi
  echo

  read -r -p "Proceed? [y/N]: " ans
  [[ "$ans" =~ ^[Yy]$ ]] || { echo "Aborted."; exit 1; }

  ask_pass

  echo "-> Creating database '$DB_NAME'..."

  if [[ -n "$DOCKER_CONTAINER" ]]; then
    docker exec -i "$DOCKER_CONTAINER" mysql \
      -u"$DB_USER" -p"$DB_PASSWORD" \
      -e "CREATE DATABASE IF NOT EXISTS \`$DB_NAME\`;"
  else
    mysql -h "$DB_HOST" -P "$DB_PORT" -u "$DB_USER" \
      -e "CREATE DATABASE IF NOT EXISTS \`$DB_NAME\`;"
  fi

  echo "Database '$DB_NAME' created."
}

check_db() {
  load_workspace_env

  echo "Checking MySQL connection..."
  echo "  Workspace: $(get_current_workspace)"
  echo "  Host: ${DB_HOST}:${DB_PORT}"
  echo "  User: ${DB_USER}"
  echo "  Database: ${DB_NAME:-<not set>}"
  echo

  ask_pass

  if mysql -h "$DB_HOST" -P "$DB_PORT" -u "$DB_USER" -e "SELECT 1" >/dev/null 2>&1; then
    echo "Connection OK"
  else
    echo "Connection FAILED"
    exit 1
  fi
}

show_size() {
  load_workspace_env

  DB_NAME="${1:-$DB_NAME}"

  if [[ -z "$DB_NAME" ]]; then
    echo "Error: DB_NAME is required. Set it in workspace .env or pass as argument."
    exit 1
  fi

  ask_pass

  echo "Database size for: $DB_NAME"
  echo "  Host: ${DB_HOST}:${DB_PORT}"
  echo

  mysql -h "$DB_HOST" -P "$DB_PORT" -u "$DB_USER" -e \
    "SELECT table_schema AS 'Database',
     ROUND(SUM(data_length + index_length) / 1024 / 1024, 2) AS 'Size (MB)'
     FROM information_schema.tables
     WHERE table_schema = '${DB_NAME}'
     GROUP BY table_schema;"
}

list_backups() {
  load_workspace_env

  shopt -s nullglob
  local files=("${BK_DIR}"/*.sql "${BK_DIR}"/*.sql.gz)

  if (( ${#files[@]} == 0 )); then
    echo "No backups found in ${BK_DIR}"
    exit 0
  fi

  echo "Backups for workspace: $(get_current_workspace)"
  echo "Directory: ${BK_DIR}"
  echo
  printf "%-20s  %-10s  %s\n" "Modified" "Size" "File"
  printf "%-20s  %-10s  %s\n" "--------" "----" "----"

  for f in $(ls -1t "${BK_DIR}"/*.sql "${BK_DIR}"/*.sql.gz 2>/dev/null); do
    local mtime size fname
    mtime=$(stat -c '%y' "$f" | cut -d'.' -f1)
    size=$(du -h "$f" | awk '{print $1}')
    fname=$(basename "$f")
    printf "%-20s  %-10s  %s\n" "$mtime" "$size" "$fname"
  done
}

show_help() {
  local current
  current="$(get_current_workspace)"

  cat <<EOF
mysql.sh - MySQL dump/restore with workspace support

WORKSPACE COMMANDS:
  ./mysql.sh workspace create <name>    Create a new workspace
  ./mysql.sh workspace list             List all workspaces
  ./mysql.sh workspace use <name>       Switch to a workspace
  ./mysql.sh workspace info             Show current workspace info
  ./mysql.sh workspace delete <name>    Delete a workspace

DATABASE COMMANDS (require active workspace):
  ./mysql.sh dump [DB_NAME] [OUTFILE]   Dump database to SQL file
  ./mysql.sh restore <FILE> [DB_NAME]   Restore database from SQL file
  ./mysql.sh list                       List backups in current workspace
  ./mysql.sh check                      Check database connection
  ./mysql.sh size [DB_NAME]             Show database size
  ./mysql.sh create [DB_NAME]           Create a new empty database
  ./mysql.sh drop [DB_NAME]             Drop database (DANGER!)

CURRENT WORKSPACE: ${current:-<none selected>}

EXAMPLES:
  # Create and configure a workspace
  ./mysql.sh workspace create production
  ./mysql.sh workspace use production
  # Edit .workspaces/production/.env with your settings

  # Backup database
  ./mysql.sh dump

  # Restore from backup
  ./mysql.sh restore backup_20260122.sql

FOLDER STRUCTURE:
  .workspaces/              # Connection profiles only
    production/.env
    local-docker/.env
  .backups/                 # Shared backup storage
    backup_20260128.sql
    backup_20260127.sql

EOF
}

# --- Main ---
case "${1:-}" in
  workspace|ws)
    case "${2:-}" in
      create)
        workspace_create "${3:-}"
        ;;
      list|ls)
        workspace_list
        ;;
      use)
        workspace_use "${3:-}"
        ;;
      info)
        workspace_info
        ;;
      delete|rm)
        workspace_delete "${3:-}"
        ;;
      *)
        echo "Usage: ./mysql.sh workspace <create|list|use|info|delete> [name]"
        exit 1
        ;;
    esac
    ;;
  dump)
    shift || true
    dump_db "${1:-}" "${2:-}"
    ;;
  restore)
    shift || true
    restore_db "${1:-}" "${2:-}"
    ;;
  list|ls)
    list_backups
    ;;
  check)
    check_db
    ;;
  size)
    shift || true
    show_size "${1:-}"
    ;;
  create)
    shift || true
    create_db "${1:-}"
    ;;
  drop)
    shift || true
    drop_db "${1:-}"
    ;;
  help|--help|-h)
    show_help
    ;;
  *)
    show_help
    exit 1
    ;;
esac
