import os
import subprocess
import sys
from pathlib import Path

SRC = Path(__file__).resolve().parents[1] / "src"


def run_module(tmp_path, *args):
    env = {**os.environ, "PYTHONPATH": str(SRC)}
    return subprocess.run(
        [sys.executable, "-m", "freefall", *args],
        cwd=tmp_path,
        env=env,
        capture_output=True,
        text=True,
        timeout=60,
    )


def test_python_dash_m_prints_usage(tmp_path):
    result = run_module(tmp_path, "--help")
    assert result.returncode == 0, result.stderr
    assert "usage" in result.stdout.lower()


def test_python_dash_m_passes_the_exit_code_through(tmp_path):
    missing = tmp_path / "missing.toml"
    result = run_module(tmp_path, "doctor", "--config", str(missing))
    assert result.returncode == 2, result.stderr
    assert "missing.toml" in result.stderr
