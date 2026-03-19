"""Shared fixtures for Auto-Dev Framework tests."""

from __future__ import annotations

import json
import os
from pathlib import Path
from unittest.mock import MagicMock, patch

import pytest


@pytest.fixture()
def state_dir(tmp_path: Path) -> Path:
    """Create a temporary STATE_DIR with minimal .state/ structure."""
    d = tmp_path / "project" / ".state"
    d.mkdir(parents=True)
    (d / "results").mkdir()
    (d / "autonomy-level").write_text("2")
    (d / "manifest.json").write_text(json.dumps({
        "version": 1,
        "tasks": {},
        "created_at": "2026-01-01T00:00:00Z",
        "updated_at": "2026-01-01T00:00:00Z",
    }))
    (d / "circuit-breaker.json").write_text(json.dumps({
        "consecutive_failures": 0,
        "max_consecutive_failures": 5,
        "total_failures_in_hour": 0,
        "max_failures_per_hour": 10,
        "status": "closed",
        "last_failure_at": None,
        "last_reset_at": None,
    }))
    (d / "config.json").write_text(json.dumps({
        "version": 1,
        "loop": {"default_interval_minutes": 15, "idle_interval_minutes": 60, "max_cycles_per_session": 20},
        "quality_gate": {"test_required": True, "lint_required": True, "max_retry": 3, "coverage_target_percent": 80, "max_cyclomatic_complexity": 10},
        "auto_task_generation": {"phases": ["refactoring", "test_coverage", "performance", "security", "proposals"], "current_phase": None, "phase_completion_criteria": {}},
        "notifications": {"batch_size": 5, "throttle_minutes": 10, "daily_report_hour": 9},
        "git": {"branch_prefix": "feature/ai-", "max_files_per_commit": 20, "max_lines_per_commit": 500},
        "docker": {"compose_file": "docker-compose.yml", "app_service": "app", "test_command": "pytest", "build_command": "pip install -r requirements.txt", "lint_command": "ruff check ."},
    }))
    (d / "session.json").write_text(json.dumps({
        "session_id": None,
        "started_at": None,
        "ended_at": None,
        "cycle_count": 0,
        "tasks_completed": 0,
        "tasks_failed": 0,
        "tasks_skipped": 0,
        "model_usage": {"opus": 0, "sonnet": 0, "haiku": 0},
        "previous_session_id": None,
        "exit_reason": None,
    }))
    (d / "context-snapshot.md").write_text("# Context Snapshot\n")
    (d / "goal-structure.md").write_text("# Goal Structure\n")
    return d


@pytest.fixture()
def project_dir(state_dir: Path) -> Path:
    """Return the project directory (parent of .state/)."""
    return state_dir.parent


@pytest.fixture()
def secrets_dir(tmp_path: Path) -> Path:
    """Create a temporary SECRETS_DIR."""
    d = tmp_path / ".secrets"
    d.mkdir(parents=True)
    return d


@pytest.fixture()
def backup_dir(tmp_path: Path) -> Path:
    """Create a temporary BACKUP_DIR."""
    d = tmp_path / ".state-backup"
    d.mkdir(parents=True)
    return d


@pytest.fixture()
def specs_dir(project_dir: Path) -> Path:
    """Create a .specs/tasks directory tree for task lifecycle tests."""
    base = project_dir / ".specs" / "tasks"
    (base / "backlog").mkdir(parents=True)
    (base / "in-progress").mkdir(parents=True)
    (base / "done").mkdir(parents=True)
    return base


@pytest.fixture()
def mock_subprocess():
    """Mock subprocess.run to prevent real process execution."""
    with patch("subprocess.run") as m:
        m.return_value = MagicMock(returncode=0, stdout=b"", stderr=b"")
        yield m


@pytest.fixture()
def mock_teams_webhook(secrets_dir: Path):
    """Write a fake Teams webhook URL into the secrets dir."""
    (secrets_dir / "teams-webhook-url").write_text("https://outlook.office.com/webhook/test")
    return secrets_dir / "teams-webhook-url"


@pytest.fixture()
def patch_immortal_dirs(project_dir: Path, secrets_dir: Path, backup_dir: Path):
    """Patch all directory constants in immortal module to use temp dirs."""
    with (
        patch("src.immortal.STATE_DIR", project_dir / ".state"),
        patch("src.immortal.PROJECT_DIR", project_dir),
        patch("src.immortal.SECRETS_DIR", secrets_dir),
        patch("src.immortal.BACKUP_DIR", backup_dir),
        patch("src.immortal.LOG_DIR", project_dir / "logs"),
    ):
        yield
