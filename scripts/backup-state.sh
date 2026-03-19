#!/bin/bash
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

# Rotate old backups
cd "$BACKUP_DIR"
ls -dt */ 2>/dev/null | tail -n +$((KEEP + 1)) | xargs -r rm -rf
echo "$(date) - Rotated, keeping $KEEP backups"
