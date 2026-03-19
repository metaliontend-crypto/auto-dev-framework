#!/bin/bash
set -euo pipefail

# Initialize a project for auto-dev
# Usage: ./init-project.sh /path/to/project

PROJECT_DIR="${1:?Usage: $0 /path/to/project}"
INSTALL_DIR="${AUTO_DEV_BASE:-/opt/auto-dev}"

echo "=== Initializing Auto-Dev Project ==="
echo "Project: $PROJECT_DIR"
echo ""

# Create project directory if needed
mkdir -p "$PROJECT_DIR"
cd "$PROJECT_DIR"

# Initialize git if not already
if [ ! -d .git ]; then
    echo "[1/5] Initializing git repository"
    git init
    git checkout -b main
else
    echo "[1/5] Git repository already exists"
fi

# Create .state directory
echo "[2/5] Creating .state directory"
mkdir -p .state
cat > .state/autonomy-level <<< "2"

# Create empty state files
cat > .state/manifest.json << 'EOF'
{
  "version": 1,
  "tasks": {},
  "created_at": "",
  "updated_at": ""
}
EOF

cat > .state/circuit-breaker.json << 'EOF'
{
  "consecutive_failures": 0,
  "max_consecutive_failures": 5,
  "total_failures_in_hour": 0,
  "max_failures_per_hour": 10,
  "status": "closed",
  "last_failure_at": null,
  "last_reset_at": null
}
EOF

# Create .specs directory
echo "[3/5] Creating .specs directory"
mkdir -p .specs/tasks/{backlog,in-progress,done}

cat > .specs/allowed-packages.json << 'EOF'
{
  "python": [],
  "node": [],
  "_comment": "Add allowed packages here. Unlisted packages will be blocked."
}
EOF

# Create goal template
echo "[4/5] Creating goal template"
if [ ! -f .state/goal-structure.md ]; then
    cat > .state/goal-structure.md << 'EOF'
# Goal Structure

## Final Goal
(Write your goal here. Can be a rough description.)

## Interpreted Scope
- Includes: []
- Excludes: []

## Tech Stack
- Frontend:
- Backend:
- Database:
- Other:

## Success Criteria
- [ ] (Define verifiable criteria)
EOF
fi

# Create .gitignore
echo "[5/5] Creating .gitignore"
cat >> .gitignore << 'EOF'

# Auto-Dev Framework
.secrets/
.state/KILL_SWITCH
*.env
!config.example.env
EOF

# Symlink project to install dir
if [ -d "$INSTALL_DIR" ]; then
    ln -sfn "$PROJECT_DIR" "$INSTALL_DIR/project"
    echo "Linked: $INSTALL_DIR/project -> $PROJECT_DIR"
fi

echo ""
echo "=== Project Initialized ==="
echo ""
echo "Next steps:"
echo "  1. Edit .state/goal-structure.md with your project goal"
echo "  2. (Optional) Add initial tasks to .specs/tasks/backlog/"
echo "  3. (Optional) Customize docker-compose.yml"
echo "  4. Start: sudo systemctl start auto-dev"
