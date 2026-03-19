#!/bin/bash
set -euo pipefail
# Watchdog: check if auto-dev service is running, restart if not.
# Called by cron every 5 minutes via /etc/cron.d/auto-dev (runs as root).
# No sudo required since cron.d jobs execute as the specified user (root).

SERVICE="auto-dev"
WEBHOOK_FILE="${AUTO_DEV_BASE:-/opt/auto-dev}/.secrets/teams-webhook-url"

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
source "$SCRIPT_DIR/lib/notify.sh"

if ! systemctl is-active --quiet "$SERVICE"; then
    echo "$(date) - $SERVICE is down, attempting restart"
    systemctl start "$SERVICE"
    sleep 10

    if systemctl is-active --quiet "$SERVICE"; then
        echo "$(date) - $SERVICE recovered"
        notify "[WARNING] Auto-Dev Recovered" "Service was down and has been restarted." "FFA500"
    else
        echo "$(date) - FAILED to restart $SERVICE"
        notify "[CRITICAL] Auto-Dev Down" "Service failed to restart. Manual intervention required." "FF0000"
    fi
else
    echo "$(date) - $SERVICE is running (OK)"
fi
