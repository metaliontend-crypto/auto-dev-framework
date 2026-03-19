"""Tests for src/immortal.py -- the immortal shell that keeps Claude Code alive."""

from __future__ import annotations

import json
import os
import re
import signal
import socket
from collections import namedtuple
from pathlib import Path
from unittest.mock import MagicMock, patch

import pytest

import sys
sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from src.immortal import (
    FatalError,
    ImmortalRunner,
    RecoverableError,
    Severity,
    _log,
    _notify_teams,
    _read_secret,
    backup_state,
    build_claude_command,
    check_disk,
    check_docker,
    check_kill_switch,
    check_network,
)


# -- _log -----------------------------------------------------------------


class TestLog:
    def test_log_format(self, capsys):
        """Verify _log outputs '[YYYY-MM-DD HH:MM:SS] [LEVEL] message' format."""
        _log("hello world", level="WARNING")
        out = capsys.readouterr().out.strip()
        pattern = r"^\[\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}\] \[WARNING\] hello world$"
        assert re.match(pattern, out), f"Unexpected log format: {out}"


# -- _read_secret ---------------------------------------------------------


class TestReadSecret:
    def test_read_secret_from_file(self, secrets_dir: Path):
        """Secret should be read from a file in SECRETS_DIR."""
        (secrets_dir / "api-key").write_text("  sk-test-123  \n")
        with patch("src.immortal.SECRETS_DIR", secrets_dir):
            assert _read_secret("api-key") == "sk-test-123"

    def test_read_secret_from_env(self, secrets_dir: Path):
        """When no file exists, fall back to AUTO_DEV_<NAME> env var."""
        with (
            patch("src.immortal.SECRETS_DIR", secrets_dir),
            patch.dict(os.environ, {"AUTO_DEV_API_KEY": "env-key-456"}),
        ):
            assert _read_secret("api-key") == "env-key-456"

    def test_read_secret_missing(self, secrets_dir: Path):
        """Return None when secret is not found anywhere."""
        with (
            patch("src.immortal.SECRETS_DIR", secrets_dir),
            patch.dict(os.environ, {}, clear=False),
        ):
            os.environ.pop("AUTO_DEV_NONEXISTENT", None)
            assert _read_secret("nonexistent") is None


# -- _notify_teams --------------------------------------------------------


class TestNotifyTeams:
    def test_notify_teams_success(self, secrets_dir: Path):
        """When webhook is configured, urllib.request is called with correct payload."""
        (secrets_dir / "teams-webhook-url").write_text("https://hook.example.com/abc")
        with patch("src.immortal.SECRETS_DIR", secrets_dir), \
             patch("src.immortal.urllib.request.urlopen") as mock_urlopen:
            _notify_teams("test message", Severity.CRITICAL)

        mock_urlopen.assert_called_once()
        req = mock_urlopen.call_args[0][0]
        assert req.full_url == "https://hook.example.com/abc"
        assert req.get_header("Content-type") == "application/json"
        payload = json.loads(req.data.decode("utf-8"))
        assert payload["title"] == "[CRITICAL] Auto-Dev"
        assert "test message" in payload["text"]
        assert payload["themeColor"] == "FF0000"

    def test_notify_teams_no_webhook(self, secrets_dir: Path, capsys):
        """When no webhook configured, notification is skipped gracefully."""
        with patch("src.immortal.SECRETS_DIR", secrets_dir):
            _notify_teams("msg", Severity.INFO)
        out = capsys.readouterr().out
        assert "skipping notification" in out.lower()


# -- check_disk -----------------------------------------------------------

DiskUsage = namedtuple("DiskUsage", ["total", "used", "free"])


class TestCheckDisk:
    def test_check_disk_ok(self):
        """Disk check passes when free space is above threshold."""
        plenty = DiskUsage(total=100 * 1024**3, used=50 * 1024**3, free=50 * 1024**3)
        with patch("src.immortal.shutil.disk_usage", return_value=plenty):
            assert check_disk() is True

    def test_check_disk_low(self):
        """When disk is low, emergency cleanup is triggered but check still passes."""
        low = DiskUsage(total=100 * 1024**3, used=99 * 1024**3, free=1 * 1024**3)
        after_cleanup = DiskUsage(total=100 * 1024**3, used=95 * 1024**3, free=5 * 1024**3)
        with (
            patch("src.immortal.shutil.disk_usage", side_effect=[low, after_cleanup]),
            patch("src.immortal._emergency_disk_cleanup") as mock_cleanup,
        ):
            assert check_disk() is True
            mock_cleanup.assert_called_once()

    def test_check_disk_fatal(self):
        """When disk is critically low even after cleanup, FatalError is raised."""
        low = DiskUsage(total=100 * 1024**3, used=99.5 * 1024**3, free=0.5 * 1024**3)
        still_low = DiskUsage(total=100 * 1024**3, used=99.5 * 1024**3, free=0.5 * 1024**3)
        with (
            patch("src.immortal.shutil.disk_usage", side_effect=[low, still_low]),
            patch("src.immortal._emergency_disk_cleanup"),
        ):
            with pytest.raises(FatalError, match="Disk full after cleanup"):
                check_disk()


# -- check_network --------------------------------------------------------


class TestCheckNetwork:
    def test_check_network_ok(self):
        """Network check returns True when connection succeeds."""
        mock_sock = MagicMock()
        with patch("src.immortal.socket.create_connection", return_value=mock_sock):
            assert check_network() is True
            mock_sock.close.assert_called_once()

    def test_check_network_fail(self):
        """Network check returns False on socket timeout."""
        with patch("src.immortal.socket.create_connection", side_effect=socket.timeout("timed out")):
            assert check_network() is False


# -- check_docker ---------------------------------------------------------


class TestCheckDocker:
    def test_check_docker_ok(self):
        """Docker check returns True when docker info succeeds."""
        with patch("src.immortal.subprocess.run") as mock_run:
            mock_run.return_value = MagicMock(returncode=0)
            assert check_docker() is True

    def test_check_docker_fail(self):
        """Docker check returns False when docker info fails."""
        with patch("src.immortal.subprocess.run") as mock_run:
            mock_run.return_value = MagicMock(returncode=1)
            assert check_docker() is False


# -- check_kill_switch ----------------------------------------------------


class TestCheckKillSwitch:
    def test_check_kill_switch_absent(self, state_dir: Path):
        """Returns False when no KILL_SWITCH file exists."""
        with patch("src.immortal.STATE_DIR", state_dir):
            assert check_kill_switch() is False

    def test_check_kill_switch_present(self, state_dir: Path):
        """Returns True when KILL_SWITCH file exists."""
        (state_dir / "KILL_SWITCH").touch()
        with patch("src.immortal.STATE_DIR", state_dir):
            assert check_kill_switch() is True


# -- backup_state ---------------------------------------------------------


class TestBackupState:
    def test_backup_state_creates_backup(self, state_dir: Path, backup_dir: Path):
        """Verify backup creates a timestamped copy of state."""
        with (
            patch("src.immortal.STATE_DIR", state_dir),
            patch("src.immortal.BACKUP_DIR", backup_dir),
            patch("src.immortal.BACKUP_KEEP_COUNT", 5),
        ):
            backup_state()
        backups = list(backup_dir.iterdir())
        assert len(backups) == 1
        backup = backups[0]
        assert (backup / "manifest.json").exists()

    def test_backup_state_rotates_old(self, state_dir: Path, backup_dir: Path):
        """Old backups beyond BACKUP_KEEP_COUNT are deleted."""
        for i in range(6):
            (backup_dir / f"2026010{i}_000000").mkdir()
        with (
            patch("src.immortal.STATE_DIR", state_dir),
            patch("src.immortal.BACKUP_DIR", backup_dir),
            patch("src.immortal.BACKUP_KEEP_COUNT", 3),
        ):
            backup_state()
        remaining = list(backup_dir.iterdir())
        assert len(remaining) <= 3


# -- build_claude_command -------------------------------------------------


class TestBuildClaudeCommand:
    def test_build_claude_command(self):
        """Verify the command list structure."""
        cmd = build_claude_command()
        assert cmd[0] == "claude"
        assert "--dangerously-skip-permissions" in cmd
        assert "--prompt" in cmd
        prompt_idx = cmd.index("--prompt")
        prompt_text = cmd[prompt_idx + 1]
        assert len(prompt_text) > 0


# -- ImmortalRunner -------------------------------------------------------


class TestImmortalRunner:
    def test_immortal_runner_shutdown_signal(self, patch_immortal_dirs, mock_subprocess):
        """SIGTERM sets running=False and triggers backup."""
        runner = ImmortalRunner()
        assert runner.running is True
        with patch("src.immortal._notify_teams"):
            runner._handle_shutdown(signal.SIGTERM, None)
        assert runner.running is False

    def test_immortal_runner_backoff(self):
        """Exponential backoff doubles each failure up to MAX_BACKOFF_SEC."""
        runner = ImmortalRunner()
        initial = runner.backoff_sec
        with patch("src.immortal._notify_teams"):
            runner.increase_backoff()
        assert runner.backoff_sec == initial * 2
        assert runner.consecutive_failures == 1
        with patch("src.immortal._notify_teams"):
            runner.increase_backoff()
        assert runner.backoff_sec == initial * 4
        assert runner.consecutive_failures == 2

    def test_immortal_runner_reset_backoff(self):
        """reset_backoff restores initial values."""
        runner = ImmortalRunner()
        with patch("src.immortal._notify_teams"):
            runner.increase_backoff()
            runner.increase_backoff()
        runner.reset_backoff()
        assert runner.consecutive_failures == 0
        from src.immortal import INITIAL_BACKOFF_SEC
        assert runner.backoff_sec == INITIAL_BACKOFF_SEC

    def test_immortal_runner_kill_switch(self, state_dir: Path, patch_immortal_dirs, mock_subprocess):
        """health_check raises FatalError when KILL_SWITCH exists."""
        (state_dir / "KILL_SWITCH").touch()
        runner = ImmortalRunner()
        with pytest.raises(FatalError, match="KILL_SWITCH"):
            runner.health_check()

    def test_immortal_runner_recoverable_error(self, patch_immortal_dirs, mock_subprocess):
        """health_check raises RecoverableError when network is down."""
        runner = ImmortalRunner()
        with (
            patch("src.immortal.check_disk", return_value=True),
            patch("src.immortal.check_network", return_value=False),
        ):
            with pytest.raises(RecoverableError, match="Network unavailable"):
                runner.health_check()

    def test_health_check_all_pass(self, patch_immortal_dirs, mock_subprocess):
        """health_check succeeds when all checks pass."""
        runner = ImmortalRunner()
        with (
            patch("src.immortal.check_disk", return_value=True),
            patch("src.immortal.check_network", return_value=True),
            patch("src.immortal.check_docker", return_value=True),
        ):
            runner.health_check()  # Should not raise

    def test_health_check_network_fail(self, patch_immortal_dirs, mock_subprocess):
        """health_check raises RecoverableError when network fails."""
        runner = ImmortalRunner()
        with (
            patch("src.immortal.check_disk", return_value=True),
            patch("src.immortal.check_network", return_value=False),
        ):
            with pytest.raises(RecoverableError, match="Network unavailable"):
                runner.health_check()
