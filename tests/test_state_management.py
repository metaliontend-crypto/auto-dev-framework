"""Tests for state file operations and directory structure."""

from __future__ import annotations

import json
from pathlib import Path

import pytest


class TestManifestJson:
    def test_manifest_json_valid_schema(self, state_dir: Path):
        """manifest.json must contain version, tasks, created_at, updated_at."""
        data = json.loads((state_dir / "manifest.json").read_text())
        assert "version" in data
        assert isinstance(data["version"], int)
        assert "tasks" in data
        assert isinstance(data["tasks"], dict)
        assert "created_at" in data
        assert "updated_at" in data


class TestCircuitBreakerJson:
    def test_circuit_breaker_json_schema(self, state_dir: Path):
        """circuit-breaker.json must have all required fields with correct types."""
        data = json.loads((state_dir / "circuit-breaker.json").read_text())
        assert data["consecutive_failures"] == 0
        assert data["max_consecutive_failures"] == 5
        assert data["total_failures_in_hour"] == 0
        assert data["max_failures_per_hour"] == 10
        assert data["status"] in ("closed", "open", "half-open")
        assert data["last_failure_at"] is None
        assert data["last_reset_at"] is None


class TestConfigJson:
    def test_config_json_schema(self, state_dir: Path):
        """config.json must contain all top-level sections."""
        data = json.loads((state_dir / "config.json").read_text())
        assert data["version"] == 1
        assert "loop" in data
        assert "quality_gate" in data
        assert "auto_task_generation" in data
        assert "notifications" in data
        assert "git" in data
        assert "docker" in data
        assert data["loop"]["default_interval_minutes"] == 15
        assert data["loop"]["idle_interval_minutes"] == 60
        assert data["loop"]["max_cycles_per_session"] == 20


class TestSessionJson:
    def test_session_json_schema(self, state_dir: Path):
        """session.json must have all required fields."""
        data = json.loads((state_dir / "session.json").read_text())
        assert data["session_id"] is None
        assert data["cycle_count"] == 0
        assert data["tasks_completed"] == 0
        assert data["tasks_failed"] == 0
        assert data["tasks_skipped"] == 0
        assert "model_usage" in data
        assert data["model_usage"]["opus"] == 0
        assert data["previous_session_id"] is None
        assert data["exit_reason"] is None


class TestAutonomyLevel:
    def test_autonomy_level_values(self, state_dir: Path):
        """Autonomy level file should accept valid values: 0, 2, 3."""
        level_file = state_dir / "autonomy-level"
        for valid_level in (0, 2, 3):
            level_file.write_text(str(valid_level))
            value = int(level_file.read_text().strip())
            assert value == valid_level


class TestDecisionsJsonl:
    def test_decisions_jsonl_append(self, state_dir: Path):
        """decisions.jsonl supports appending multiple JSON-lines entries."""
        decisions_file = state_dir / "decisions.jsonl"
        entries = [
            {"timestamp": "2026-01-01T00:00:00Z", "decision": "start project", "reason": "initial"},
            {"timestamp": "2026-01-01T01:00:00Z", "decision": "add tests", "reason": "quality"},
        ]
        for entry in entries:
            with open(decisions_file, "a") as f:
                f.write(json.dumps(entry) + "\n")

        lines = decisions_file.read_text().strip().split("\n")
        assert len(lines) == 2
        for line in lines:
            parsed = json.loads(line)
            assert "timestamp" in parsed
            assert "decision" in parsed
            assert "reason" in parsed


class TestKillSwitch:
    def test_kill_switch_creation_and_detection(self, state_dir: Path):
        """Test the full lifecycle: absent -> created -> detected -> removed."""
        ks = state_dir / "KILL_SWITCH"
        assert not ks.exists()
        ks.touch()
        assert ks.exists()
        ks.unlink()
        assert not ks.exists()


class TestStateDirectoryStructure:
    def test_state_directory_structure(self, state_dir: Path):
        """After init, all required files must exist in .state/."""
        required_files = [
            "manifest.json",
            "circuit-breaker.json",
            "config.json",
            "session.json",
            "context-snapshot.md",
            "goal-structure.md",
            "autonomy-level",
        ]
        for fname in required_files:
            assert (state_dir / fname).exists(), f"Missing required state file: {fname}"
        assert (state_dir / "results").is_dir()


class TestTaskLifecycle:
    def test_task_lifecycle(self, specs_dir: Path):
        """Test a task moving from backlog -> in-progress -> done."""
        task_file = "task-001.md"
        task_content = "# Task 001\nImplement feature X"

        backlog = specs_dir / "backlog" / task_file
        backlog.write_text(task_content)
        assert backlog.exists()

        in_progress = specs_dir / "in-progress" / task_file
        backlog.rename(in_progress)
        assert not backlog.exists()
        assert in_progress.exists()
        assert in_progress.read_text() == task_content

        done = specs_dir / "done" / task_file
        in_progress.rename(done)
        assert not in_progress.exists()
        assert done.exists()
        assert done.read_text() == task_content
