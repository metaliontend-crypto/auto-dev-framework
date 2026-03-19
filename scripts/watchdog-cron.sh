#!/bin/bash
# Watchdog: check if auto-dev service is running, restart if not.
# Called by cron every 5 minutes.

SERVICE="auto-dev"
WEBHOOK_FILE="${AUTO_DEV_BASE:-/opt/auto-dev}/.secrets/teams-webhook-url"

notify() {
    local title="$1" text="$2" color="$3"
    if [ -f "$WEBHOOK_FILE" ]; then
        local url
        url=$(cat "$WEBHOOK_FILE")
        curl -s -X POST -H "Content-Type: application/json" \
            -d "{\"title\":\"$title\",\"text\":\"$text\",\"themeColor\":\"$color\"}" \
            "$url" > /dev/null 2>&1
    fi
}

if ! systemctl is-active --quiet "$SERVICE"; then
    echo "$(date) - $SERVICE is down, attempting restart"
    sudo systemctl start "$SERVICE"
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
