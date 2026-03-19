#!/bin/bash
set -euo pipefail

# Check branch naming convention
# Allowed:
#   - main (only for initial commits when no prior commits exist)
#   - feature/ai-*

branch=$(git rev-parse --abbrev-ref HEAD)

# Allow feature/ai-* branches
if [[ "$branch" == feature/ai-* ]]; then
    echo "Branch OK: ${branch}"
    exit 0
fi

# Allow main only for initial setup (no prior commits)
if [[ "$branch" == "main" ]]; then
    commit_count=$(git rev-list --count HEAD 2>/dev/null || echo "0")
    if [ "$commit_count" -le 1 ]; then
        echo "Branch OK: ${branch} (initial setup)"
        exit 0
    fi
    echo "ERROR: Direct commits to 'main' are not allowed!"
    echo "  Current branch: ${branch}"
    echo "  Please create a feature branch: feature/ai-<description>"
    echo "  Example: git checkout -b feature/ai-add-auth"
    exit 1
fi

# Block all other branches
echo "ERROR: Invalid branch name '${branch}'!"
echo "  Allowed patterns:"
echo "    - feature/ai-*  (e.g., feature/ai-add-auth)"
echo "    - main           (initial setup only)"
echo "  Please rename your branch:"
echo "    git checkout -b feature/ai-<description>"
exit 1
