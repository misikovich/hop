"""Bad frame counts should stop before capture or a planner turn."""

import sys

import pytest

from freefall import cli
from freefall.config import load_config


@pytest.mark.parametrize(
    "name, value",
    [
        ("ring_size", -1),
        ("ring_size", 0),
        ("ring_size", sys.maxsize + 1),
        ("frames_per_turn", -1),
        ("frames_per_turn", 0),
    ],
)
@pytest.mark.parametrize("source", ["toml", "environment"])
def test_invalid_count_stops_before_doctor(tmp_path, monkeypatch, capsys, name, value, source):
    config = tmp_path / "config.toml"
    env = f"FREEFALL_{name.upper()}"
    monkeypatch.delenv(env, raising=False)
    if source == "toml":
        config.write_text(f"{name} = {value}\n", encoding="utf-8")
    else:
        config.write_text("", encoding="utf-8")
        monkeypatch.setenv(env, str(value))

    assert cli.main(["doctor", "--config", str(config)]) == 2
    assert name in capsys.readouterr().err


def test_positive_counts_can_override_lower_priority_values(tmp_path, monkeypatch):
    config = tmp_path / "config.toml"
    config.write_text("ring_size = 0\n", encoding="utf-8")
    monkeypatch.setenv("FREEFALL_RING_SIZE", "1")
    monkeypatch.setenv("FREEFALL_FRAMES_PER_TURN", "0")

    # Requesting more frames than the ring holds still uses the available frames.
    cfg = load_config(config, {"frames_per_turn": 2})
    assert (cfg.ring_size, cfg.frames_per_turn) == (1, 2)
