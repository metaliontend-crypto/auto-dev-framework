#!/bin/bash
# Weekly maintenance. Called by cron Sunday 03:00 (as root).

set -euo pipefail

INSTALL_DIR="${AUTO_DEV_BASE:-/opt/auto-dev}"
PROJECT_DIR="${AUTO_DEV_PROJECT:-$INSTALL_DIR/project}"
WEBHOOK_FILE="$INSTALL_DIR/.secrets/teams-webhook-url"
LOG="/var/log/auto-dev/maintenance.log"

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
source "$SCRIPT_DIR/lib/notify.sh"

log() { echo "$(date '+%Y-%m-%d %H:%M:%S') $1" >> "$LOG"; }

notify "[MAINTENANCE] Starting" "Weekly maintenance window" "0076D7"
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
    notify "[MAINTENANCE] Rebooting" "Kernel update requires reboot. Auto-recovery via systemd." "0076D7"
    reboot
else
    systemctl restart auto-dev 2>/dev/null || true
    log "Service restarted"
    notify "[MAINTENANCE] Complete" "No reboot required. Service restarted." "0076D7"
fi

log "=== Maintenance End ==="
