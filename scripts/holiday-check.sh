#!/bin/bash
set -euo pipefail
# Holiday check: set autonomy level to 3 on holidays.
# Called by cron daily at 08:55.
# Customize HOLIDAYS array for your locale.

PROJECT_DIR="${AUTO_DEV_PROJECT:-/opt/auto-dev/project}"
LEVEL_FILE="$PROJECT_DIR/.state/autonomy-level"

# Japan public holidays 2026 (update annually)
HOLIDAYS=(
    "2026-01-01"  # New Year
    "2026-01-12"  # Coming of Age Day
    "2026-02-11"  # National Foundation Day
    "2026-02-23"  # Emperor's Birthday
    "2026-03-20"  # Vernal Equinox
    "2026-04-29"  # Showa Day
    "2026-05-03"  # Constitution Memorial Day
    "2026-05-04"  # Greenery Day
    "2026-05-05"  # Children's Day
    "2026-05-06"  # Substitute Holiday
    "2026-07-20"  # Marine Day
    "2026-08-11"  # Mountain Day
    "2026-09-21"  # Respect for the Aged Day
    "2026-09-22"  # Autumnal Equinox
    "2026-09-23"  # Substitute Holiday
    "2026-10-12"  # Sports Day
    "2026-11-03"  # Culture Day
    "2026-11-23"  # Labor Thanksgiving Day
)

TODAY=$(date +%Y-%m-%d)
DAY_OF_WEEK=$(date +%u)  # 1=Mon, 7=Sun

IS_HOLIDAY=false

# Check weekends
if [ "$DAY_OF_WEEK" -ge 6 ]; then
    IS_HOLIDAY=true
fi

# Check holidays
for h in "${HOLIDAYS[@]}"; do
    if [ "$TODAY" = "$h" ]; then
        IS_HOLIDAY=true
        break
    fi
done

# Friday evening transition: if today is Friday and hour >= 18, set Level 3
CURRENT_HOUR=$(date +%H)
if [ "$DAY_OF_WEEK" -eq 5 ] && [ "$CURRENT_HOUR" -ge 18 ]; then
    IS_HOLIDAY=true
fi

if [ "$IS_HOLIDAY" = true ]; then
    echo "$(date) - Holiday/Weekend/Friday-evening detected, setting Level 3"
    echo "3" > "$LEVEL_FILE"
else
    echo "$(date) - Workday, setting Level 2"
    echo "2" > "$LEVEL_FILE"
fi
