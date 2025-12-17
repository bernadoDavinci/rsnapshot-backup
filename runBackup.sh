#!/bin/bash

# Logging
LOGFILE="/var/log/rsnapshot-backup.log"
TASKS_DIR="/opt/backup/tasks"

# Function to log messages with fresh timestamp per message
log_message() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $1" >> "$LOGFILE"
}

# Get current date information
DAY_OF_MONTH=$(date +%d)
DAY_OF_WEEK=$(date +%u)  # 1=Monday, 7=Sunday

log_message "Starting backup script"
log_message "Day of month: $DAY_OF_MONTH, Day of week: $DAY_OF_WEEK"

# --- Job / env handling -------------------------------------------------
# The script accepts an optional job name as first parameter. If present,
# it will look for a tasks/<job>.env file next to this script and source it.
# Variables defined there (for example HEARTBEAT_BASE) override defaults.

JOB_NAME="$1"
if [ -n "$JOB_NAME" ]; then
    # prevent path traversal; only use basename
    JOB_BASENAME=$(basename "$JOB_NAME")
    ENV_FILE="$TASKS_DIR/${JOB_BASENAME}.env"
    if [ -f "$ENV_FILE" ]; then
        log_message "Parsing env file safely: $ENV_FILE"
        # Safe parser: accept only simple assignments like VAR=VALUE or export VAR=VALUE
        # - skip blank lines and lines starting with #
        # - support single- and double-quoted values (no expansion)
        # - reject values containing characters that could indicate command substitution
        while IFS= read -r line || [ -n "$line" ]; do
            # remove leading/trailing whitespace
            line="$(echo "$line" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')"
            [ -z "$line" ] && continue
            case "$line" in
                \#*) continue ;; # full-line comment
            esac

            # allow 'export VAR=...'
            if echo "$line" | grep -Eq '^[[:space:]]*export[[:space:]]+'; then
                line="$(echo "$line" | sed -E 's/^[[:space:]]*export[[:space:]]+//')"
            fi

            # must match VAR=VALUE
            if echo "$line" | grep -Eq '^[A-Za-z_][A-Za-z0-9_]*='; then
                varname="${line%%=*}"
                value="${line#*=}"

                # trim varname
                varname="$(echo "$varname" | sed -e 's/[[:space:]]*$//')"

                # handle quoted values
                if [[ "$value" == '"'*'"' ]]; then
                    # double-quoted: remove surrounding quotes and unescape \" and \\\ only
                    value="${value:1:${#value}-2}"
                    value="$(echo "$value" | sed -e 's/\\"/"/g' -e 's/\\\\/\\/g')"
                elif [[ "$value" == "'"*"'" ]]; then
                    # single-quoted: remove surrounding quotes, take raw
                    value="${value:1:${#value}-2}"
                else
                    # unquoted: trim whitespace
                    value="$(echo "$value" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')"
                fi

                # security: disallow values containing `, $(), $[, ${{ or backticks which may indicate substitution
                if echo "$value" | grep -qE '[`$]'; then
                    log_message "Skipping variable $varname: value contains forbidden characters"
                    continue
                fi

                # export into environment without evaluation
                export "$varname=$value"
                log_message "Set variable from env: $varname=***"
            else
                log_message "Skipping invalid line in env file: $line"
            fi
        done < "$ENV_FILE"
    else
        log_message "Env file not found: $ENV_FILE (continuing with defaults)"
    fi
else
    log_message "No job name provided; not sourcing any env file"
fi


# Decide whether to run weekly/monthly in addition to daily
RUN_WEEKLY=false
RUN_MONTHLY=false
if [ "$DAY_OF_WEEK" = "7" ]; then
    RUN_WEEKLY=true
fi
if [ "$DAY_OF_MONTH" = "01" ]; then
    RUN_MONTHLY=true
fi

# Heartbeat base — no default. If not set or empty, no heartbeat will be sent.
# Can be provided via tasks/<job>.env by setting HEARTBEAT_BASE, e.g.
# HEARTBEAT_BASE="https://uptime.betterstack.com/api/v1/heartbeat/your_token"
# Intentionally do not set a fallback here to avoid accidental external calls.

# 1) Always run sync first
log_message "Running rsnapshot sync"
sync_output=$(/usr/bin/rsnapshot sync 2>&1)
sync_exit=$?
if [ $sync_exit -ne 0 ]; then
    log_message "rsnapshot sync failed with exit code $sync_exit"
    # Try to send heartbeat (best-effort) with sync exit
    if [ -n "$HEARTBEAT_BASE" ]; then
        if command -v curl >/dev/null 2>&1; then
            hb_url="${HEARTBEAT_BASE}/${sync_exit}"
            if ! curl -fsS --retry 3 --max-time 10 -X POST -d "$sync_output" "$hb_url" >/dev/null 2>&1; then
                log_message "Warnung: Heartbeat-Aufruf an $hb_url fehlgeschlagen"
            fi
        else
            log_message "Warnung: curl nicht gefunden; Heartbeat nicht gesendet"
        fi
    else
        log_message "Heartbeat nicht konfiguriert (HEARTBEAT_BASE leer); kein Heartbeat gesendet"
    fi
    exit $sync_exit
fi
log_message "rsnapshot sync completed successfully"

# 2) Run daily (always)
log_message "Running rsnapshot daily"
daily_output=$(/usr/bin/rsnapshot daily 2>&1)
daily_exit=$?
if [ $daily_exit -ne 0 ]; then
    log_message "rsnapshot daily failed with exit code $daily_exit"
fi

# 3) Run weekly on Sundays (if applicable)
weekly_exit=0
weekly_output=""
if [ "$RUN_WEEKLY" = true ]; then
    log_message "Running rsnapshot weekly"
    weekly_output=$(/usr/bin/rsnapshot weekly 2>&1)
    weekly_exit=$?
    if [ $weekly_exit -ne 0 ]; then
        log_message "rsnapshot weekly failed with exit code $weekly_exit"
    fi
fi

# 4) Optionally run monthly (if first of month)
monthly_exit=0
monthly_output=""
if [ "$RUN_MONTHLY" = true ]; then
    log_message "Running rsnapshot monthly"
    monthly_output=$(/usr/bin/rsnapshot monthly 2>&1)
    monthly_exit=$?
    if [ $monthly_exit -ne 0 ]; then
        log_message "rsnapshot monthly failed with exit code $monthly_exit"
    fi
fi

# Determine overall exit: sum individual exit codes (sync already handled)
# This produces 0 on full success, >0 if any step returned non-zero.
overall_exit=$((daily_exit + weekly_exit + monthly_exit))

# Combine outputs for heartbeat
combined_output="--- rsnapshot sync output ---\n$sync_output\n--- rsnapshot daily output ---\n$daily_output\n"
if [ -n "$weekly_output" ]; then
    combined_output+="--- rsnapshot weekly output ---\n$weekly_output\n"
fi
if [ -n "$monthly_output" ]; then
    combined_output+="--- rsnapshot monthly output ---\n$monthly_output\n"
fi

# Send heartbeat (best-effort) with overall exit
if [ -n "$HEARTBEAT_BASE" ]; then
    HEARTBEAT_URL="${HEARTBEAT_BASE}/${overall_exit}"
    if command -v curl >/dev/null 2>&1; then
        if ! curl -fsS --retry 3 --max-time 10 -X POST -d "$combined_output" "$HEARTBEAT_URL" >/dev/null 2>&1; then
            log_message "Warnung: Heartbeat-Aufruf an $HEARTBEAT_URL fehlgeschlagen"
        fi
    else
        log_message "Warnung: curl nicht gefunden; Heartbeat nicht gesendet"
    fi
else
    log_message "Heartbeat nicht konfiguriert (HEARTBEAT_BASE leer); kein Heartbeat gesendet"
fi

if [ $overall_exit -eq 0 ]; then
    log_message "rsnapshot operations completed successfully"
    exit 0
else
    log_message "One or more rsnapshot operations failed; exit code $overall_exit"
    exit $overall_exit
fi
