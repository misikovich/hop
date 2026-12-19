"""The product is called Hop. It was called Freefall, and the Python package,
modules and source folders keep that name (this fork merges upstream changes).

  NAME                  the name people see
  migrate_legacy_paths  moves ~/.freefall, ~/.config/freefall and the macOS
                        Application Support and Logs folders to their Hop
                        names, leaving a symlink at each old path
  apply_env_aliases     HOP_* environment variables work as the FREEFALL_*
                        ones the code reads
"""

from __future__ import annotations

import os
import sys
from pathlib import Path

NAME = "Hop"

LEGACY_FOLDERS = [
    (".freefall", ".hop"),
    (".config/freefall", ".config/hop"),
]
if sys.platform == "darwin":
    LEGACY_FOLDERS += [
        ("Library/Application Support/Freefall", "Library/Application Support/Hop"),
        ("Library/Logs/Freefall", "Library/Logs/Hop"),
    ]


def migrate_legacy_paths(home: Path | None = None) -> list[str]:
    """Move each old folder to its new name and leave a symlink behind, so
    nothing that still uses an old path breaks. Never merges: when both
    exist, both stay. Returns the folders moved."""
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
            # No link possible (Windows without the privilege): put the folder
            # back, so tools that still read the old path keep their data.
            try:
                dst.rename(src)
            except OSError:
                pass
            continue
        moved.append(old)
    return moved


def apply_env_aliases(env: dict | None = None) -> None:
    """HOP_X sets FREEFALL_X unless FREEFALL_X is already set."""
    env = os.environ if env is None else env
    for key in [k for k in env if k.startswith("HOP_")]:
        env.setdefault("FREEFALL_" + key[4:], env[key])
