"""Tests for shell scripts using subprocess execution."""

from __future__ import annotations

import os
import subprocess
from pathlib import Path

import pytest

SCRIPTS_DIR = Path(__file__).resolve().parent.parent / "scripts"
HOLIDAY_CHECK = SCRIPTS_DIR / "holiday-check.sh"


@pytest.fixture()
def holiday_env(tmp_path: Path) -> dict[str, str]:
    """Return an environment dict with AUTO_DEV_PROJECT pointing to a temp dir."""
    project = tmp_path / "project"
    state = project / ".state"
    state.mkdir(parents=True)
    (state / "autonomy-level").write_text("2")
    env = os.environ.copy()
    env["AUTO_DEV_PROJECT"] = str(project)
    return env


class TestHolidayCheck:
    def _run_holiday_script(self, env: dict[str, str], fake_date: str, fake_dow: str) -> str:
        """Run holiday-check.sh with faked date and day-of-week.

        We prepend a shim that overrides the `date` command so the script
        sees deterministic values regardless of the real system clock.
        """
        shim = f"""
        date() {{
            case "$1" in
                +%Y-%m-%d) echo "{fake_date}" ;;
                +%u)       echo "{fake_dow}" ;;
                *)         command date "$@" ;;
            esac
        }}
        export -f date
        source {HOLIDAY_CHECK}
        """
        result = subprocess.run(
            ["bash", "-c", shim],
            env=env,
            capture_output=True,
            text=True,
            timeout=10,
        )
        return result.stdout

    def _read_level(self, env: dict[str, str]) -> str:
        """Read the autonomy-level file content."""
        project = Path(env["AUTO_DEV_PROJECT"])
        return (project / ".state" / "autonomy-level").read_text().strip()

    def test_holiday_check_weekday(self, holiday_env: dict[str, str]):
        """On a normal weekday, autonomy level should be set to 2."""
        self._run_holiday_script(holiday_env, "2026-03-18", "3")
        assert self._read_level(holiday_env) == "2"

    def test_holiday_check_weekend(self, holiday_env: dict[str, str]):
        """On a weekend, autonomy level should be set to 3."""
        self._run_holiday_script(holiday_env, "2026-03-21", "6")
        assert self._read_level(holiday_env) == "3"

    def test_holiday_check_holiday(self, holiday_env: dict[str, str]):
        """On a known holiday (Vernal Equinox), level should be 3."""
        self._run_holiday_script(holiday_env, "2026-03-20", "5")
        assert self._read_level(holiday_env) == "3"
