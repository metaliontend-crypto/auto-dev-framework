#!/bin/bash
set -euo pipefail

# Check commit size limits
# - Max 20 staged files
# - Max 500 total changed lines

MAX_FILES=20
MAX_LINES=500

# Count staged files
staged_files=$(git diff --cached --name-only | wc -l)

if [ "$staged_files" -gt "$MAX_FILES" ]; then
    echo "ERROR: Commit too large!"
    echo "  Staged files: ${staged_files} (max: ${MAX_FILES})"
    echo "  Please split this commit into smaller chunks."
    echo "  Tip: Use 'git add -p' to stage partial changes."
    exit 1
fi

# Count total changed lines (additions + deletions)
changed_lines=$(git diff --cached --numstat | grep -v '^-' | awk '{ added += $1; removed += $2 } END { print added + removed }')
changed_lines=${changed_lines:-0}

if [ "$changed_lines" -gt "$MAX_LINES" ]; then
    echo "ERROR: Commit too large!"
    echo "  Changed lines: ${changed_lines} (max: ${MAX_LINES})"
    echo "  Please split this commit into smaller chunks."
    echo "  Tip: Break the task into subtasks with fewer changes each."
    exit 1
fi

echo "Commit size OK: ${staged_files} files, ${changed_lines} lines changed."
exit 0
