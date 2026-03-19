#!/bin/bash
# Collect system metrics. Called by cron every minute.
# Outputs TSV to daily file. 30-day retention.

METRICS_DIR="${AUTO_DEV_BASE:-/opt/auto-dev}/metrics"
mkdir -p "$METRICS_DIR"

TODAY=$(date +%Y-%m-%d)
TIMESTAMP=$(date +%s)

CPU_USAGE=$(top -bn1 | grep "Cpu(s)" | awk '{print $2}' 2>/dev/null || echo "0")
MEM_USED=$(free -m | awk '/Mem:/{printf "%.1f", $3/$2*100}' 2>/dev/null || echo "0")
DISK_USED=$(df / --output=pcent | tail -1 | tr -d ' %' 2>/dev/null || echo "0")
DOCKER_CONTAINERS=$(docker ps -q 2>/dev/null | wc -l)

printf '%s\t%s\t%s\t%s\t%s\n' \
    "$TIMESTAMP" "$CPU_USAGE" "$MEM_USED" "$DISK_USED" "$DOCKER_CONTAINERS" \
    >> "$METRICS_DIR/$TODAY.tsv"

# Prune old metrics (30 days)
find "$METRICS_DIR" -name "*.tsv" -mtime +30 -delete 2>/dev/null || true
