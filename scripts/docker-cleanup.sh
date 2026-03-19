#!/bin/bash
# Docker cleanup. Called by cron daily at 03:00.

set -euo pipefail

echo "=== Docker Cleanup: $(date) ==="

# Stopped containers (24h+)
docker container prune -f --filter "until=24h" 2>/dev/null || true

# Dangling images
docker image prune -f 2>/dev/null || true

# Unused volumes (excluding labeled ones)
docker volume prune -f --filter "label!=keep" 2>/dev/null || true

# Build cache (7 days+)
docker builder prune -f --filter "until=168h" 2>/dev/null || true

# Report
echo "--- Disk Usage ---"
docker system df 2>/dev/null || true
df -h /
echo "=================="
