#!/bin/bash
set -euo pipefail
# Backup .state directory. Called by cron every 6 hours.

PROJECT_DIR="${AUTO_DEV_PROJECT:-/opt/auto-dev/project}"
BACKUP_DIR="${AUTO_DEV_BASE:-/opt/auto-dev}/.state-backup"
KEEP=5

STATE_DIR="$PROJECT_DIR/.state"
if [ ! -d "$STATE_DIR" ]; then
    echo "$(date) - No .state directory, skipping"
    exit 0
fi

mkdir -p "$BACKUP_DIR"
TIMESTAMP=$(date +%Y%m%d_%H%M%S)
cp -a "$STATE_DIR" "$BACKUP_DIR/$TIMESTAMP"
echo "$(date) - Backed up to $BACKUP_DIR/$TIMESTAMP"

# Rotate old backups (safe: uses absolute paths, no cd)
find "$BACKUP_DIR" -maxdepth 1 -mindepth 1 -type d -printf '%T@ %p\n' 2>/dev/null | sort -rn | tail -n +$((KEEP + 1)) | cut -d' ' -f2- | xargs -r rm -rf
echo "$(date) - Rotated, keeping $KEEP backups"
