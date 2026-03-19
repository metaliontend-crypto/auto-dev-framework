#!/bin/bash
set -euo pipefail

# Initialize a project for auto-dev
# Usage: ./init-project.sh /path/to/project

PROJECT_DIR="${1:?Usage: $0 /path/to/project}"
INSTALL_DIR="${AUTO_DEV_BASE:-/opt/auto-dev}"
TEMPLATE_DIR="${INSTALL_DIR}/templates/state"

echo "=== Initializing Auto-Dev Project ==="
echo "Project: $PROJECT_DIR"
echo ""

# Create project directory if needed
mkdir -p "$PROJECT_DIR"
cd "$PROJECT_DIR"

# Initialize git if not already
if [ ! -d .git ]; then
    echo "[1/10] Initializing git repository"
    git init
    git checkout -b main
else
    echo "[1/10] Git repository already exists"
fi

# Create .state directory
echo "[2/10] Creating .state directory"
mkdir -p .state
mkdir -p .state/results
cat > .state/autonomy-level <<< "2"

# Create empty state files with timestamps
NOW="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

cat > .state/manifest.json << EOF
{
  "version": 1,
  "tasks": {},
  "created_at": "${NOW}",
  "updated_at": "${NOW}"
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

# Copy state templates
echo "[3/10] Copying state templates"
if [ -d "$TEMPLATE_DIR" ]; then
    cp "$TEMPLATE_DIR/config.json" .state/config.json
    cp "$TEMPLATE_DIR/session.json" .state/session.json
    cp "$TEMPLATE_DIR/context-snapshot.md" .state/context-snapshot.md
else
    echo "  Warning: Template directory not found at $TEMPLATE_DIR"
    echo "  Creating default state files inline"

    cat > .state/config.json << 'EOF'
{
  "version": 1,
  "loop": {
    "default_interval_minutes": 15,
    "idle_interval_minutes": 60,
    "max_cycles_per_session": 20
  },
  "quality_gate": {
    "test_required": true,
    "lint_required": true,
    "max_retry": 3,
    "coverage_target_percent": 80,
    "max_cyclomatic_complexity": 10
  },
  "auto_task_generation": {
    "phases": ["refactoring", "test_coverage", "performance", "security", "proposals"],
    "current_phase": null,
    "phase_completion_criteria": {
      "refactoring": {"max_cyclomatic_complexity": 10},
      "test_coverage": {"min_coverage_percent": 80},
      "performance": {"benchmark_pass": true},
      "security": {"zero_findings": true},
      "proposals": {"human_approval_required": true}
    }
  },
  "notifications": {
    "batch_size": 5,
    "throttle_minutes": {
      "info": 60,
      "warning": 10,
      "critical": 2
    },
    "suppression_escalation_count": 5,
    "daily_report_hour": 9
  },
  "git": {
    "branch_prefix": "feature/ai-",
    "max_files_per_commit": 20,
    "max_lines_per_commit": 500
  },
  "docker": {
    "compose_file": "docker-compose.yml",
    "app_service": "app",
    "test_command": "pytest",
    "build_command": "pip install -r requirements.txt",
    "lint_command": "ruff check .",
    "type_check_command": null,
    "coverage_command": null
  }
}
EOF

    cat > .state/session.json << 'EOF'
{
  "session_id": null,
  "started_at": null,
  "ended_at": null,
  "cycle_count": 0,
  "tasks_completed": 0,
  "tasks_failed": 0,
  "tasks_skipped": 0,
  "model_usage": {
    "opus": 0,
    "sonnet": 0,
    "haiku": 0
  },
  "last_snapshot_at": null,
  "previous_session_id": null,
  "exit_reason": null
}
EOF

    cat > .state/context-snapshot.md << 'EOF'
# Context Snapshot

## Last Updated
(timestamp)

## Current Focus
(what the system was working on)

## Recent Decisions
(last 5 key decisions and reasoning)

## Blocked Items
(any items that are blocked or skipped)

## Next Actions
(what should happen next)
EOF
fi

# Create current.json and notifications-log.json
cat > .state/current.json << 'EOF'
{
  "task_id": null,
  "title": null,
  "priority": null,
  "complexity": null,
  "started_at": null,
  "retry_count": 0,
  "dependencies_met": true
}
EOF

cat > .state/notifications-log.json << 'EOF'
{
  "last_sent": {},
  "suppressed_count": {}
}
EOF

# Create .specs directory
echo "[4/10] Creating .specs directory"
mkdir -p .specs/tasks/{backlog,in-progress,done}

cat > .specs/allowed-packages.json << 'EOF'
{
  "python": [],
  "node": [],
  "_comment": "Add allowed packages here. Unlisted packages will be blocked."
}
EOF

# Create goal template
echo "[5/10] Creating goal template"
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
echo "[6/10] Creating .gitignore"
if ! grep -q "# Auto-Dev Framework" .gitignore 2>/dev/null; then
    cat >> .gitignore << 'EOF'

# Auto-Dev Framework
.secrets/
.state/KILL_SWITCH
*.env
!config.example.env
EOF
fi

# Install pre-commit hooks if available
echo "[7/10] Installing pre-commit hooks"
if [ -f "$INSTALL_DIR/scripts/hooks/install-hooks.sh" ]; then
    bash "$INSTALL_DIR/scripts/hooks/install-hooks.sh" 2>/dev/null || echo "  Pre-commit hooks installation skipped (pre-commit not available)"
elif [ -f "$INSTALL_DIR/../scripts/hooks/install-hooks.sh" ]; then
    bash "$INSTALL_DIR/../scripts/hooks/install-hooks.sh" 2>/dev/null || echo "  Pre-commit hooks installation skipped (pre-commit not available)"
else
    echo "  Pre-commit hooks not found, skipping"
fi

# Deploy CLAUDE.md from template
echo "[8/10] Deploying CLAUDE.md"
CLAUDE_TEMPLATE="$INSTALL_DIR/templates/CLAUDE.md.template"
if [ -f "$CLAUDE_TEMPLATE" ]; then
    cp "$CLAUDE_TEMPLATE" "$PROJECT_DIR/CLAUDE.md"
    echo "  Deployed CLAUDE.md from template"
elif [ -f "$INSTALL_DIR/../templates/CLAUDE.md.template" ]; then
    cp "$INSTALL_DIR/../templates/CLAUDE.md.template" "$PROJECT_DIR/CLAUDE.md"
    echo "  Deployed CLAUDE.md from source template"
else
    echo "  WARNING: CLAUDE.md.template not found. Claude Code will run without operational rules."
fi

# Deploy Skills (.claude/commands/)
echo "[9/10] Deploying Skills"
mkdir -p "$PROJECT_DIR/.claude/commands"
SKILLS_SOURCE="$INSTALL_DIR/../.claude/commands"
[ -d "$INSTALL_DIR/.claude/commands" ] && SKILLS_SOURCE="$INSTALL_DIR/.claude/commands"
if [ -d "$SKILLS_SOURCE" ]; then
    cp "$SKILLS_SOURCE"/*.md "$PROJECT_DIR/.claude/commands/" 2>/dev/null || true
    echo "  Deployed $(ls "$PROJECT_DIR/.claude/commands/"*.md 2>/dev/null | wc -l) skills"
else
    echo "  WARNING: Skills not found. Claude Code will run without project skills."
fi

# Symlink project to install dir
echo "[10/10] Linking project"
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
echo "  3. (Optional) Customize .state/config.json for your project"
echo "  4. (Optional) Customize docker-compose.yml"
echo "  5. Start: sudo systemctl start auto-dev"
