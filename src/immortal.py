#!/usr/bin/env python3
"""immortal.py - The immortal shell that keeps Claude Code alive.

Responsibilities (only 3):
1. Start and monitor a Claude Code process
2. Recover from failures with pattern-specific handling
3. Notify systemd watchdog

This module intentionally has NO development logic.
All intelligence lives in Claude Code Skills.
"""

from __future__ import annotations

import json
import os
import shutil
import signal
import socket
import subprocess
import sys
import threading
import time
import urllib.error
import urllib.request
from datetime import datetime
from enum import Enum, auto
from pathlib import Path
from typing import Any

try:
    import sdnotify

    _notifier = sdnotify.SystemdNotifier()
except ImportError:
    _notifier = None

# ━━━ Configuration ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

BASE_DIR = Path(os.environ.get("AUTO_DEV_BASE", "/opt/auto-dev"))
PROJECT_DIR = Path(os.environ.get("AUTO_DEV_PROJECT", BASE_DIR / "project"))
STATE_DIR = PROJECT_DIR / ".state"
SECRETS_DIR = BASE_DIR / ".secrets"
BACKUP_DIR = BASE_DIR / ".state-backup"
LOG_DIR = Path(os.environ.get("AUTO_DEV_LOG", "/var/log/auto-dev"))

DISK_THRESHOLD_GB = float(os.environ.get("AUTO_DEV_DISK_THRESHOLD_GB", "2.0"))
DISK_FATAL_THRESHOLD_GB = float(os.environ.get("AUTO_DEV_DISK_FATAL_GB", "1.0"))
MAX_BACKOFF_SEC = int(os.environ.get("AUTO_DEV_MAX_BACKOFF", "300"))
INITIAL_BACKOFF_SEC = int(os.environ.get("AUTO_DEV_INITIAL_BACKOFF", "5"))
BACKUP_KEEP_COUNT = int(os.environ.get("AUTO_DEV_BACKUP_KEEP", "5"))
MIN_SESSION_DURATION_SEC = int(os.environ.get("AUTO_DEV_MIN_SESSION_SEC", "60"))
FAILURE_WARNING_THRESHOLD = 5
FAILURE_CRITICAL_THRESHOLD = 10


# ━━━ Severity ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━


class Severity(Enum):
    INFO = auto()
    WARNING = auto()
    CRITICAL = auto()


SEVERITY_COLORS = {
    Severity.INFO: "0076D7",
    Severity.WARNING: "FFA500",
    Severity.CRITICAL: "FF0000",
}


# ━━━ Exceptions ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━


class RecoverableError(Exception):
    """Error that can be recovered from with backoff."""


class FatalError(Exception):
    """Error that requires human intervention."""


# ━━━ Helpers ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━


def _log(msg: str, *, level: str = "INFO") -> None:
    ts = datetime.now().strftime("%Y-%m-%d %H:%M:%S")
    print(f"[{ts}] [{level}] {msg}", flush=True)


def _read_secret(name: str) -> str | None:
    path = SECRETS_DIR / name
    if path.exists():
        return path.read_text().strip()
    # Fallback to environment variable
    env_key = f"AUTO_DEV_{name.upper().replace('-', '_')}"
    return os.environ.get(env_key)


def _notify_teams(message: str, severity: Severity) -> None:
    webhook_url = _read_secret("teams-webhook-url")
    if not webhook_url:
        _log("Teams webhook not configured, skipping notification", level="WARNING")
        return

    payload = {
        "title": f"[{severity.name}] Auto-Dev",
        "text": f"{datetime.now().isoformat()} — {message}",
        "themeColor": SEVERITY_COLORS[severity],
    }
    try:
        data = json.dumps(payload).encode("utf-8")
        req = urllib.request.Request(
            webhook_url,
            data=data,
            headers={"Content-Type": "application/json"},
            method="POST",
        )
        urllib.request.urlopen(req, timeout=10)  # noqa: S310
    except (urllib.error.URLError, OSError) as e:
        _log(f"Failed to send Teams notification: {e}", level="WARNING")


def _notify_watchdog() -> None:
    if _notifier:
        _notifier.notify("WATCHDOG=1")


def _notify_ready() -> None:
    if _notifier:
        _notifier.notify("READY=1")


def _notify_status(status: str) -> None:
    if _notifier:
        _notifier.notify(f"STATUS={status}")


# ━━━ Health Checks ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━


def check_disk() -> bool:
    usage = shutil.disk_usage("/")
    free_gb = usage.free / (1024**3)
    if free_gb < DISK_THRESHOLD_GB:
        _log(f"Disk critically low: {free_gb:.1f}GB free", level="CRITICAL")
        _emergency_disk_cleanup()
        free_gb = shutil.disk_usage("/").free / (1024**3)
        if free_gb < DISK_FATAL_THRESHOLD_GB:
            raise FatalError(f"Disk full after cleanup: {free_gb:.1f}GB")
    return True


def check_network() -> bool:
    try:
        sock = socket.create_connection(("api.anthropic.com", 443), timeout=5)
        sock.close()
        return True
    except (socket.timeout, OSError):
        return False


def check_docker() -> bool:
    result = subprocess.run(
        ["docker", "info"],
        timeout=10,
        capture_output=True,
        check=False,
    )
    return result.returncode == 0


def _emergency_disk_cleanup() -> None:
    _log("Running emergency disk cleanup", level="WARNING")
    cmds = [
        ["docker", "system", "prune", "-f", "--filter", "until=24h"],
        ["journalctl", "--vacuum-size=500M"],
    ]
    for cmd in cmds:
        try:
            subprocess.run(cmd, timeout=60, capture_output=True, check=False)
        except (subprocess.SubprocessError, OSError) as e:
            _log(f"Cleanup command failed: {cmd[0]}: {e}", level="WARNING")


# ━━━ State Management ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━


def backup_state() -> None:
    if not STATE_DIR.exists():
        return
    BACKUP_DIR.mkdir(parents=True, exist_ok=True)
    ts = datetime.now().strftime("%Y%m%d_%H%M%S")
    tmp_dest = BACKUP_DIR / f".tmp-{ts}"
    dest = BACKUP_DIR / ts
    try:
        shutil.copytree(STATE_DIR, tmp_dest)
        os.rename(tmp_dest, dest)
        _log(f"State backed up to {dest}")
    except Exception as e:
        _log(f"State backup failed: {e}", level="WARNING")
        # Clean up partial temp copy
        if tmp_dest.exists():
            shutil.rmtree(tmp_dest, ignore_errors=True)

    # Rotate old backups
    backups = sorted(
        [d for d in BACKUP_DIR.iterdir() if not d.name.startswith(".tmp-")],
        reverse=True,
    )
    for old in backups[BACKUP_KEEP_COUNT:]:
        shutil.rmtree(old, ignore_errors=True)


def check_kill_switch() -> bool:
    return (STATE_DIR / "KILL_SWITCH").exists()


# ━━━ Claude Code Session ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━


def build_claude_command() -> list[str]:
    """Build the Claude Code CLI command."""
    cmd = [
        "claude",
        "--dangerously-skip-permissions",
    ]

    # Initial prompt: read state and continue
    prompt = (
        "状態ファイルを読み、自律開発を開始せよ。"
        ".state/goal-structure.md を読みゴールを把握し、"
        ".state/manifest.json からタスク状態を確認し、"
        ".state/context-snapshot.md から直近の文脈を復元し、"
        ".state/decisions.jsonl から過去の判断を把握せよ。"
        "状態ファイルが存在しない場合は初期化を行え。"
        "/loop-orchestrator を開始して自律開発を続行せよ。"
    )
    cmd.extend(["--prompt", prompt])

    return cmd


def run_session(runner: ImmortalRunner) -> int:
    """Run a single Claude Code session. Returns exit code."""
    cmd = build_claude_command()
    _log(f"Starting Claude Code session: {' '.join(cmd[:3])}...")

    env = os.environ.copy()
    # Inject API key from secrets
    api_key = _read_secret("anthropic-api-key")
    if api_key:
        env["ANTHROPIC_API_KEY"] = api_key

    proc = subprocess.Popen(
        cmd,
        cwd=str(PROJECT_DIR),
        env=env,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
    )

    # Register process on runner for signal handler access
    runner._current_proc = proc

    try:
        # Stream output to log
        if proc.stdout:
            for line in iter(proc.stdout.readline, b""):
                text = line.decode("utf-8", errors="replace").rstrip()
                if text:
                    _log(f"[claude] {text}")
                # Periodic watchdog notification while session is alive
                _notify_watchdog()

        return proc.wait()
    except Exception:
        proc.kill()
        proc.wait()
        raise
    finally:
        runner._current_proc = None


# ━━━ Main Loop ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━


class ImmortalRunner:
    def __init__(self) -> None:
        self.running = True
        self.backoff_sec = INITIAL_BACKOFF_SEC
        self.consecutive_failures = 0
        self._current_proc: subprocess.Popen | None = None
        self._shutdown_event = threading.Event()
        signal.signal(signal.SIGTERM, self._handle_shutdown)
        signal.signal(signal.SIGINT, self._handle_shutdown)

    def _handle_shutdown(self, signum: int, frame: Any) -> None:
        _log("Shutdown signal received, cleaning up...")
        self.running = False
        self._shutdown_event.set()

        # Terminate child process if running
        proc = self._current_proc
        if proc:
            _log("Terminating child process...")
            try:
                proc.terminate()
                try:
                    proc.wait(timeout=10)
                except subprocess.TimeoutExpired:
                    _log("Child did not exit, sending SIGKILL", level="WARNING")
                    proc.kill()
                    proc.wait(timeout=5)
            except Exception as e:
                _log(f"Error terminating child: {e}", level="WARNING")

        _notify_teams("Shutdown signal received", Severity.INFO)
        backup_state()

    def reset_backoff(self) -> None:
        self.backoff_sec = INITIAL_BACKOFF_SEC
        self.consecutive_failures = 0

    def increase_backoff(self) -> None:
        self.consecutive_failures += 1
        self.backoff_sec = min(self.backoff_sec * 2, MAX_BACKOFF_SEC)
        if self.consecutive_failures >= FAILURE_WARNING_THRESHOLD:
            _notify_teams(
                f"Consecutive failures: {self.consecutive_failures}",
                Severity.CRITICAL,
            )
        if self.consecutive_failures >= FAILURE_CRITICAL_THRESHOLD:
            _notify_teams(
                "10+ consecutive failures. Consider manual intervention.",
                Severity.CRITICAL,
            )

    def health_check(self) -> None:
        """Run all health checks. Raises on fatal issues."""
        # Kill switch
        if check_kill_switch():
            raise FatalError("KILL_SWITCH detected")

        # Disk
        check_disk()  # raises FatalError if unrecoverable

        # Network
        if not check_network():
            raise RecoverableError("Network unavailable (api.anthropic.com)")

        # Docker
        if not check_docker():
            _log("Docker daemon unhealthy, attempting restart", level="WARNING")
            subprocess.run(
                ["sudo", "systemctl", "restart", "docker"],
                timeout=60,
                check=False,
            )
            time.sleep(10)
            if not check_docker():
                raise RecoverableError("Docker daemon failed to recover")

    def run(self) -> None:
        _notify_ready()
        _notify_teams("Auto-Dev started", Severity.INFO)
        _log("ImmortalRunner started")

        # Ensure state directory exists
        STATE_DIR.mkdir(parents=True, exist_ok=True)
        LOG_DIR.mkdir(parents=True, exist_ok=True)

        while self.running:
            try:
                # Health check
                self.health_check()

                # Watchdog
                _notify_watchdog()
                _notify_status(
                    f"failures={self.consecutive_failures} "
                    f"backoff={self.backoff_sec}s"
                )

                # Run session with duration tracking
                session_start = time.monotonic()
                exit_code = run_session(self)
                session_duration = time.monotonic() - session_start

                if exit_code == 0:
                    _log(f"Session ended normally (duration: {session_duration:.0f}s)")
                    # Protect against rapid restart loops
                    if session_duration >= MIN_SESSION_DURATION_SEC:
                        self.reset_backoff()
                    else:
                        _log(
                            f"Session too short ({session_duration:.0f}s < "
                            f"{MIN_SESSION_DURATION_SEC}s), treating as soft failure",
                            level="WARNING",
                        )
                        self.increase_backoff()
                else:
                    _log(f"Session exited with code {exit_code}", level="WARNING")
                    self.increase_backoff()

                # Backup state after each session
                backup_state()

            except FatalError as e:
                _log(f"Fatal error: {e}", level="CRITICAL")
                _notify_teams(f"Fatal: {e}. Shutting down.", Severity.CRITICAL)
                self.running = False
                break

            except RecoverableError as e:
                _log(f"Recoverable error: {e}", level="WARNING")
                self.increase_backoff()

            except Exception as e:
                _log(f"Unexpected error: {e}", level="ERROR")
                _notify_teams(
                    "Unexpected error occurred. Check logs.", Severity.WARNING
                )
                self.increase_backoff()

            if self.running:
                _log(f"Sleeping {self.backoff_sec}s before next session...")
                # Interruptible sleep - returns immediately if shutdown_event is set
                self._shutdown_event.wait(self.backoff_sec)

        _log("ImmortalRunner stopped")


def main() -> None:
    runner = ImmortalRunner()
    runner.run()


if __name__ == "__main__":
    main()
