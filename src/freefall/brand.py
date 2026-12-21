"""Product naming, legacy Freefall path migration, and HOP_* env aliases."""

from __future__ import annotations

import os
from collections.abc import MutableMapping
from pathlib import Path

NAME = "Hop"

LEGACY_FOLDERS = [
    (".freefall", ".hop"),
    (".config/freefall", ".config/hop"),
    ("Library/Application Support/Freefall", "Library/Application Support/Hop"),
    ("Library/Logs/Freefall", "Library/Logs/Hop"),
]


def migrate_legacy_paths(home: Path | None = None) -> list[str]:
    """Move legacy Freefall folders to Hop names and leave symlinks behind."""
    home = home or Path.home()
    moved = []
    for old, new in LEGACY_FOLDERS:
        src, dst = home / old, home / new
        if src.is_symlink() or not src.is_dir() or dst.exists():
            continue
        try:
            dst.parent.mkdir(parents=True, exist_ok=True)
            src.rename(dst)
        except OSError:
            continue
        try:
            src.symlink_to(dst, target_is_directory=True)
        except OSError:
            try:
                dst.rename(src)
            except OSError:
                pass
            continue
        moved.append(old)
    return moved


def apply_env_aliases(env: MutableMapping[str, str] | None = None) -> None:
    """HOP_X sets FREEFALL_X unless FREEFALL_X is already set."""
    env = os.environ if env is None else env
    for key in [k for k in env if k.startswith("HOP_")]:
        env.setdefault("FREEFALL_" + key[4:], env[key])
