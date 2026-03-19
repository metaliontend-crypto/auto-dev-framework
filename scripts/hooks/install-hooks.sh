#!/bin/bash
set -euo pipefail

# Install pre-commit hooks for Auto-Dev Framework
# Tries pre-commit framework first, falls back to manual installation

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
GIT_HOOKS_DIR="${PROJECT_ROOT}/.git/hooks"

echo "=== Installing Pre-Commit Hooks ==="
echo "Project root: ${PROJECT_ROOT}"

# Try to install using pre-commit framework
install_with_precommit() {
    echo ""
    echo "--- Method 1: pre-commit framework ---"

    # Install pre-commit if not available
    if ! command -v pre-commit &>/dev/null; then
        echo "pre-commit not found. Installing via pip..."
        if command -v pip3 &>/dev/null; then
            pip3 install pre-commit --quiet
        elif command -v pip &>/dev/null; then
            pip install pre-commit --quiet
        else
            echo "WARNING: pip not found. Skipping pre-commit framework installation."
            return 1
        fi
    fi

    echo "Running pre-commit install..."
    cd "${PROJECT_ROOT}"
    pre-commit install
    echo "pre-commit hooks installed successfully."
    return 0
}

# Fallback: manual hook installation
install_manually() {
    echo ""
    echo "--- Method 2: Manual hook installation (fallback) ---"

    mkdir -p "${GIT_HOOKS_DIR}"

    # Create pre-commit hook that calls our scripts
    cat > "${GIT_HOOKS_DIR}/pre-commit" << 'HOOK_EOF'
#!/bin/bash
set -euo pipefail

# Auto-Dev Framework pre-commit hook (manual fallback)
# This hook runs all checks defined in scripts/hooks/

PROJECT_ROOT="$(git rev-parse --show-toplevel)"
HOOKS_DIR="${PROJECT_ROOT}/scripts/hooks"

echo "=== Running pre-commit checks ==="

failed=0

# 1. Branch protection
echo ""
echo "--- Branch protection ---"
if ! "${HOOKS_DIR}/check-branch.sh"; then
    failed=1
fi

# 2. Commit size check
echo ""
echo "--- Commit size check ---"
if ! "${HOOKS_DIR}/check-commit-size.sh"; then
    failed=1
fi

# 3. Secret detection
echo ""
echo "--- Secret detection ---"
if ! "${HOOKS_DIR}/check-no-secrets.sh"; then
    failed=1
fi

# 4. Gitleaks (if available)
if command -v gitleaks &>/dev/null; then
    echo ""
    echo "--- Gitleaks ---"
    if ! gitleaks protect --staged --no-banner; then
        failed=1
    fi
else
    echo ""
    echo "WARNING: gitleaks not installed. Skipping gitleaks check."
    echo "  Install: https://github.com/gitleaks/gitleaks#installing"
fi

if [ "$failed" -eq 1 ]; then
    echo ""
    echo "=== Pre-commit checks FAILED ==="
    exit 1
fi

echo ""
echo "=== All pre-commit checks passed ==="
exit 0
HOOK_EOF

    chmod +x "${GIT_HOOKS_DIR}/pre-commit"
    echo "Manual pre-commit hook installed at: ${GIT_HOOKS_DIR}/pre-commit"
}

# Ensure hook scripts are executable
echo ""
echo "--- Making hook scripts executable ---"
chmod +x "${SCRIPT_DIR}/check-commit-size.sh"
chmod +x "${SCRIPT_DIR}/check-branch.sh"
chmod +x "${SCRIPT_DIR}/check-no-secrets.sh"
echo "Done."

# Try pre-commit framework first, fall back to manual
if install_with_precommit; then
    echo ""
    echo "=== Installation complete (pre-commit framework) ==="
else
    echo ""
    echo "pre-commit framework installation failed. Using manual fallback."
    install_manually
    echo ""
    echo "=== Installation complete (manual fallback) ==="
fi

echo ""
echo "To test the hooks, try: git commit --allow-empty -m 'test hooks'"
