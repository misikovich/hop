"""~/.hop holds the task store, so it stays private (0700)."""

from freefall.tasks import TaskStore


def mode(path):
    return path.stat().st_mode & 0o777


def test_task_store_creates_a_private_data_dir(tmp_path, monkeypatch):
    monkeypatch.setenv("HOME", str(tmp_path))
    TaskStore(tmp_path / ".hop" / "tasks.sqlite").close()
    assert mode(tmp_path / ".hop") == 0o700
