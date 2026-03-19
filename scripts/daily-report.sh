#!/bin/bash
set -euo pipefail
# Daily report to Teams. Called by cron at 09:00.

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
source "$SCRIPT_DIR/lib/notify.sh"

METRICS_DIR="${AUTO_DEV_BASE:-/opt/auto-dev}/metrics"
YESTERDAY=$(date -d yesterday +%Y-%m-%d 2>/dev/null || date -v-1d +%Y-%m-%d)
METRICS_FILE="$METRICS_DIR/$YESTERDAY.tsv"


# Collect metrics
MAX_CPU="N/A"
MAX_MEM="N/A"
MAX_DISK="N/A"

if [ -f "$METRICS_FILE" ]; then
    MAX_CPU=$(awk -F'\t' '{print $2}' "$METRICS_FILE" | sort -n | tail -1)
    MAX_MEM=$(awk -F'\t' '{print $3}' "$METRICS_FILE" | sort -n | tail -1)
    MAX_DISK=$(awk -F'\t' '{print $4}' "$METRICS_FILE" | sort -n | tail -1)
fi

# Service info
UPTIME=$(systemctl show auto-dev --property=ActiveEnterTimestamp --value 2>/dev/null || echo "N/A")
RESTARTS=$(systemctl show auto-dev --property=NRestarts --value 2>/dev/null || echo "N/A")

# Task counts (if project exists)
PROJECT_DIR="${AUTO_DEV_PROJECT:-/opt/auto-dev/project}"
DONE_COUNT=0
BACKLOG_COUNT=0
if [ -d "$PROJECT_DIR/.specs/tasks/done" ]; then
    DONE_COUNT=$(find "$PROJECT_DIR/.specs/tasks/done" -name "*.md" | wc -l)
fi
if [ -d "$PROJECT_DIR/.specs/tasks/backlog" ]; then
    BACKLOG_COUNT=$(find "$PROJECT_DIR/.specs/tasks/backlog" -name "*.md" | wc -l)
fi

# Send report
REPORT_TITLE="Daily Report - $(date +%Y-%m-%d)"
REPORT_TEXT="**Resources**: CPU Peak ${MAX_CPU}% | Mem Peak ${MAX_MEM}% | Disk ${MAX_DISK}%\n\n**Service**: Up since ${UPTIME} | Restarts: ${RESTARTS}\n\n**Tasks**: Done ${DONE_COUNT} | Backlog ${BACKLOG_COUNT}"
WEBHOOK_FILE="${AUTO_DEV_BASE:-/opt/auto-dev}/.secrets/teams-webhook-url"
notify "$REPORT_TITLE" "$REPORT_TEXT" "0076D7"

echo "$(date) - Daily report sent"
