#!/bin/bash
set -euo pipefail

# Scan staged files for secret patterns
# Skip: .secrets/ directory, config.example.env

SECRET_PATTERNS=(
    'sk-ant-[a-zA-Z0-9_-]+'
    'sk-[a-zA-Z0-9_-]{20,}'
    'AKIA[0-9A-Z]{16}'
    'AIza[0-9A-Za-z_-]{35}'
    'AccountKey=[a-zA-Z0-9+/=]{20,}'
    'https://[a-zA-Z0-9.-]*\.webhook\.office\.com/[^ "'"'"']*'
    'password\s*[:=]\s*["\x27][^"\x27]{4,}["\x27]'
    'api[_-]?key\s*[:=]\s*["\x27][^"\x27]{8,}["\x27]'
    'secret\s*[:=]\s*["\x27][^"\x27]{8,}["\x27]'
)

# Get staged files, excluding .secrets/ and config.example.env
staged_files=$(git diff --cached --name-only --diff-filter=ACMR | \
    grep -v '^\.secrets/' | \
    grep -v 'config\.example\.env' | \
    grep -v '\.pre-commit-config\.yaml' | \
    grep -v 'check-no-secrets\.sh' || true)

if [ -z "$staged_files" ]; then
    echo "No files to scan for secrets."
    exit 0
fi

found_secrets=0

for pattern in "${SECRET_PATTERNS[@]}"; do
    # Check each staged file for secret patterns
    matches=$(echo "$staged_files" | xargs git diff --cached -U0 -- 2>/dev/null | \
        grep -E "^\+" | grep -v "^+++" | \
        grep -iE "$pattern" || true)

    if [ -n "$matches" ]; then
        if [ "$found_secrets" -eq 0 ]; then
            echo "ERROR: Potential secrets detected in staged changes!"
            echo "============================================"
        fi
        echo ""
        echo "Pattern: ${pattern}"
        echo "Matches:"
        echo "$matches" | head -5
        found_secrets=1
    fi
done

if [ "$found_secrets" -eq 1 ]; then
    echo ""
    echo "============================================"
    echo "Please remove secrets before committing."
    echo "  - Use environment variables instead"
    echo "  - Store secrets in .secrets/ directory"
    echo "  - Use config.example.env for templates"
    exit 1
fi

echo "Secret scan passed: no secrets detected."
exit 0
