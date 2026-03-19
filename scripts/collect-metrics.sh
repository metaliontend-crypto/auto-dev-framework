#!/bin/bash
set -euo pipefail
# Collect system metrics. Called by cron every minute.
# Outputs TSV to daily file. 30-day retention.

METRICS_DIR="${AUTO_DEV_BASE:-/opt/auto-dev}/metrics"
mkdir -p "$METRICS_DIR"

TODAY=$(date +%Y-%m-%d)
TIMESTAMP=$(date +%s)

CPU_USAGE=$(top -bn1 2>/dev/null | grep "Cpu(s)" | awk '{print $2}' || true)
CPU_USAGE="${CPU_USAGE:-0}"
MEM_USED=$(free -m 2>/dev/null | awk '/Mem:/{printf "%.1f", $3/$2*100}' || true)
MEM_USED="${MEM_USED:-0}"
DISK_USED=$(df / --output=pcent 2>/dev/null | tail -1 | tr -d ' %' || true)
DISK_USED="${DISK_USED:-0}"
DOCKER_CONTAINERS=$(docker ps -q 2>/dev/null | wc -l || true)
DOCKER_CONTAINERS="${DOCKER_CONTAINERS:-0}"

printf '%s\t%s\t%s\t%s\t%s\n' \
    "$TIMESTAMP" "$CPU_USAGE" "$MEM_USED" "$DISK_USED" "$DOCKER_CONTAINERS" \
    >> "$METRICS_DIR/$TODAY.tsv"

# Prune old metrics (30 days)
find "$METRICS_DIR" -name "*.tsv" -mtime +30 -delete 2>/dev/null || true
