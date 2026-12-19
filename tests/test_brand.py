"""The Hop rename: old Freefall folders move over, HOP_* env vars work, and
the `hop` command is checked by the safety gate like `freefall`."""

from pathlib import Path

from freefall import brand
from freefall.safety.gate import starts_freefall_agent


def test_old_folder_moves_and_leaves_a_link(tmp_path: Path):
    old = tmp_path / ".freefall"
    old.mkdir()
    (old / "tasks.sqlite").write_text("x")
    assert ".freefall" in brand.migrate_legacy_paths(tmp_path)
    assert (tmp_path / ".hop" / "tasks.sqlite").read_text() == "x"
    assert old.is_symlink() and (old / "tasks.sqlite").read_text() == "x"
    assert brand.migrate_legacy_paths(tmp_path) == []  # a second run does nothing


def test_never_merges_when_both_exist(tmp_path: Path):
    (tmp_path / ".config" / "freefall").mkdir(parents=True)
    (tmp_path / ".config" / "hop").mkdir(parents=True)
    assert ".config/freefall" not in brand.migrate_legacy_paths(tmp_path)
    assert not (tmp_path / ".config" / "freefall").is_symlink()


def test_hop_env_vars_alias_freefall_ones():
    env = {"HOP_STT_LANGUAGE": "fr", "HOP_POINTER": "dexter", "FREEFALL_POINTER": "off"}
    brand.apply_env_aliases(env)
    assert env["FREEFALL_STT_LANGUAGE"] == "fr"
    assert env["FREEFALL_POINTER"] == "off"  # an explicit FREEFALL_ value wins


def test_gate_checks_the_hop_command():
    assert starts_freefall_agent("hop run --live --yes-live hi") == "deny"
    assert starts_freefall_agent("~/bin/hop serve --no-confirm") == "deny"
    assert starts_freefall_agent('hop run "open Notes"') == "confirm"
    assert starts_freefall_agent("hopscotch run fast") is None
    assert starts_freefall_agent("Hop, run the tests") is None
