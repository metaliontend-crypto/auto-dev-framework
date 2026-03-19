#!/bin/bash
# Weekly maintenance. Called by cron Sunday 03:00 (as root).

set -euo pipefail

INSTALL_DIR="${AUTO_DEV_BASE:-/opt/auto-dev}"
PROJECT_DIR="${AUTO_DEV_PROJECT:-$INSTALL_DIR/project}"
WEBHOOK_FILE="$INSTALL_DIR/.secrets/teams-webhook-url"
LOG="/var/log/auto-dev/maintenance.log"

log() { echo "$(date '+%Y-%m-%d %H:%M:%S') $1" >> "$LOG"; }
notify() {
    if [ -f "$WEBHOOK_FILE" ]; then
        local url
        url=$(cat "$WEBHOOK_FILE")
        curl -s -X POST -H "Content-Type: application/json" \
            -d "{\"title\":\"[MAINTENANCE] $1\",\"text\":\"$2\",\"themeColor\":\"0076D7\"}" \
            "$url" > /dev/null 2>&1
    fi
}

notify "Starting" "Weekly maintenance window"
log "=== Maintenance Start ==="

# 1. Backup state
log "Backing up state..."
if [ -d "$PROJECT_DIR/.state" ]; then
    mkdir -p "$INSTALL_DIR/.state-backup"
    cp -a "$PROJECT_DIR/.state" "$INSTALL_DIR/.state-backup/maintenance-$(date +%Y%m%d)"
fi

# 2. OS updates
log "Applying OS updates..."
if command -v apt-get &>/dev/null; then
    apt-get update -qq && apt-get upgrade -y -qq >> "$LOG" 2>&1
elif command -v yum &>/dev/null; then
    yum update -y -q >> "$LOG" 2>&1
elif command -v dnf &>/dev/null; then
    dnf update -y -q >> "$LOG" 2>&1
fi

# 3. Docker image updates
log "Updating Docker images..."
if [ -f "$INSTALL_DIR/docker-compose.yml" ]; then
    docker compose -f "$INSTALL_DIR/docker-compose.yml" pull >> "$LOG" 2>&1 || true
fi

# 4. Docker cleanup
log "Docker cleanup..."
"$INSTALL_DIR/scripts/docker-cleanup.sh" >> "$LOG" 2>&1 || true

# 5. Reboot check
if [ -f /var/run/reboot-required ]; then
    log "Reboot required"
    notify "Rebooting" "Kernel update requires reboot. Auto-recovery via systemd."
    reboot
else
    systemctl restart auto-dev 2>/dev/null || true
    log "Service restarted"
    notify "Complete" "No reboot required. Service restarted."
fi

log "=== Maintenance End ==="
