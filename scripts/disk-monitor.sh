#!/bin/bash
# Disk usage monitor. Called by cron every 15 minutes.

THRESHOLD_WARNING=80
THRESHOLD_CRITICAL=90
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

USAGE=$(df / --output=pcent | tail -1 | tr -d ' %')

if [ "$USAGE" -ge "$THRESHOLD_CRITICAL" ]; then
    echo "$(date) - CRITICAL: Disk at ${USAGE}%, running emergency cleanup"

    docker system prune -f --filter "until=24h" 2>/dev/null
    journalctl --vacuum-size=500M 2>/dev/null
    find /tmp -type f -mtime +1 -delete 2>/dev/null

    NEW_USAGE=$(df / --output=pcent | tail -1 | tr -d ' %')
    notify "[CRITICAL] Disk ${USAGE}% -> ${NEW_USAGE}%" "Emergency cleanup executed." "FF0000"

elif [ "$USAGE" -ge "$THRESHOLD_WARNING" ]; then
    echo "$(date) - WARNING: Disk at ${USAGE}%"
    notify "[WARNING] Disk ${USAGE}%" "Consider manual cleanup." "FFA500"

else
    echo "$(date) - OK: Disk at ${USAGE}%"
fi
