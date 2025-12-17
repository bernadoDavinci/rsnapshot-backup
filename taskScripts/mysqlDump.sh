#!/usr/bin/env bash
set -euo pipefail

# Usage: mysqlDump.sh -H host -u user -p password -d dbname -b backupdir
usage() {
  cat <<EOF
Usage: $0 -H host -u user -p password -d dbname -b backupdir
  or:  $0 host user password dbname [backupdir]

This script creates a gzipped mysqldump in /backup by default (or the directory you provide).
EOF
  exit 2
}

# Read parameters (flags) or positional args. All four values are required.
HOST=""
USER=""
PASSWORD=""
DBNAME=""
BACKUP_DIR=""

while getopts ":H:u:p:d:b:" opt; do
  case "$opt" in
    H) HOST="$OPTARG" ;;
    u) USER="$OPTARG" ;;
    p) PASSWORD="$OPTARG" ;;
    d) DBNAME="$OPTARG" ;;
    b) BACKUP_DIR="$OPTARG" ;;
    :) echo "Missing argument for -$OPTARG" >&2; usage ;;
    \?) echo "Invalid option: -$OPTARG" >&2; usage ;;
  esac
done
shift $((OPTIND-1))

# If positional args provided, accept host user password dbname and optional backupdir
if [ -z "$HOST" ] && [ $# -ge 4 ]; then
  HOST="$1"; USER="$2"; PASSWORD="$3"; DBNAME="$4"
  if [ $# -ge 5 ]; then
    BACKUP_DIR="$5"
  fi
fi

# Ensure required parameters are present
if [ -z "$HOST" ] || [ -z "$USER" ] || [ -z "$PASSWORD" ] || [ -z "$DBNAME" ]; then
  echo "Missing required parameters." >&2
  usage
fi

# Set default backup dir if not provided
if [ -z "$BACKUP_DIR" ]; then
  BACKUP_DIR="/backup"
fi

# Configuration
# OUTFILE will be placed into the (possibly overridden) BACKUP_DIR
OUTFILE="${BACKUP_DIR}/${DBNAME}.sql.gz"

# Check that required tools are available
command -v mysqldump >/dev/null 2>&1 || { echo "mysqldump nicht gefunden. Bitte installieren."; exit 1; }
command -v gzip >/dev/null 2>&1 || { echo "gzip nicht gefunden. Bitte installieren."; exit 1; }

# Create backup directory (if needed)
mkdir -p "$BACKUP_DIR"

# Create dump and compress
echo "Starte Backup von ${DBNAME} nach ${OUTFILE} ..."
# MYSQL_PWD is set only for the call so the password doesn't appear in the process list
# Options:
#  --routines  -> export stored procedures and functions
#  --triggers  -> export triggers
#  --single-transaction + --quick ensures a consistent, fast dump without long locks (for InnoDB)
#  --no-tablespaces avoids dumping InnoDB tablespace metadata which requires the PROCESS privilege
MYSQL_PWD="$PASSWORD" mysqldump -h "$HOST" -u "$USER" --single-transaction --quick --routines --triggers --no-tablespaces "$DBNAME" | gzip > "$OUTFILE"

# With 'set -o pipefail' the script detects errors from the pipe automatically.
if [ "${PIPESTATUS[0]:-0}" -ne 0 ]; then
  echo "Fehler: mysqldump ist fehlgeschlagen."
  exit 1
fi

echo "Backup erfolgreich: ${OUTFILE}"