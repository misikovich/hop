"""One agent acts on this Mac at a time via an exclusive POSIX flock."""

from __future__ import annotations

import fcntl
import os
from contextlib import contextmanager
from pathlib import Path
from typing import Iterator

FILE_NAME = "acting.lock"
MESSAGE = "Another Hop agent is acting on this computer. Stop it first (Esc twice, or Stop in the app), then try again."


class AgentActing(ValueError):
    def __init__(self, message: str = MESSAGE):
        super().__init__(message)


class LockUnavailable(AgentActing):
    def __init__(self, exc: OSError):
        why = exc.strerror or type(exc).__name__
        super().__init__(
            f"Hop cannot create its acting lock ({why}), so it will not act. "
            "Check that your home folder is writable, then try again."
        )


def lock_path() -> Path:
    """Fixed per user: a run cannot pick another lock with --data-dir."""
    return Path.home() / ".hop" / FILE_NAME


@contextmanager
def acting() -> Iterator[None]:
    """Hold the acting lock for the block; raise AgentActing if held."""
    path = lock_path()
    try:
        path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
        fd = os.open(path, os.O_CREAT | os.O_RDWR, 0o600)
    except OSError as exc:
        raise LockUnavailable(exc) from None
    try:
        try:
            fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise AgentActing() from None
        yield
    finally:
        os.close(fd)
