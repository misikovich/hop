"""Minimal in-memory dry-run executor stub for offline Brain tests."""

from __future__ import annotations

from dataclasses import dataclass, field
from typing import Any

from freefall.commands import Command
from freefall.types import ExecResult, Frame


@dataclass(frozen=True)
class AXElement:
    role: str
    title: str = ""
    description: str = ""
    identifier: str = ""


@dataclass
class _Posted:
    kind: str
    x: float | None = None
    y: float | None = None
    key: str | None = None
    text: str | None = None
    button: str = "left"

    def describe(self) -> str:
        if self.key is not None:
            return f"{self.kind}({self.key})"
        if self.text is not None:
            return f"{self.kind}({self.text!r})"
        if self.x is not None and self.y is not None:
            return f"{self.kind}({self.x:.0f},{self.y:.0f})"
        return self.kind


@dataclass
class _StubHeld:
    keys: list[str] = field(default_factory=list)
    button: str | None = None

    def describe(self) -> str:
        items = list(self.keys)
        if self.button:
            items.append(f"mouse:{self.button}")
        return ", ".join(items) if items else "none"


class DryRunBackend:
    def __init__(self) -> None:
        self.posted: list[_Posted] = []
        self.held = _StubHeld()

    def post(self, kind: str, **kw: Any) -> _Posted:
        ev = _Posted(kind=kind, **kw)
        self.posted.append(ev)
        return ev

    def release_all(self) -> list[str]:
        out: list[str] = []
        for k in reversed(self.held.keys):
            self.post("key_up", key=k)
            out.append(k)
        if self.held.button:
            btn = self.held.button
            self.post("mouse_up", button=btn)
            out.append(f"mouse:{btn}")
        self.held.keys.clear()
        self.held.button = None
        return out


class Executor:
    def __init__(self, backend: DryRunBackend, clock: Any, killswitch: Any = None) -> None:
        self.backend = backend
        self.clock = clock
        self.killswitch = killswitch
        self.held = backend.held
        self.stopping = None

    def _to_pt(self, frame: Frame | None, x: float, y: float) -> tuple[float, float]:
        if frame and frame.display and frame.width and frame.height:
            d = frame.display
            return (d.x + x * d.width_pt / frame.width, d.y + y * d.height_pt / frame.height)
        return (x, y)

    async def execute(self, cmd: Command, frame: Frame | None) -> ExecResult:
        if self.killswitch is not None and self.killswitch.stopped:
            return ExecResult(command=cmd, posted_t=self.clock.now(), error="killed")
        v = cmd.verb
        a = cmd.args
        t = self.clock.now()
        evs: list[_Posted] = []
        opened_app: str | None = None
        if v in ("click", "double"):
            px, py = self._to_pt(frame, a.get("x", 0), a.get("y", 0))
            btn = a.get("button", "left")
            count = 2 if v == "double" else int(a.get("count", 1))
            evs.append(self.backend.post("mouse_move", x=px, y=py))
            for _ in range(count):
                evs.append(self.backend.post("mouse_down", x=px, y=py, button=btn))
                evs.append(self.backend.post("mouse_up", x=px, y=py, button=btn))
        elif v == "move":
            px, py = self._to_pt(frame, a.get("x", 0), a.get("y", 0))
            evs.append(self.backend.post("mouse_move", x=px, y=py))
        elif v == "drag":
            x1, y1 = self._to_pt(frame, a.get("x1", a.get("x", 0)), a.get("y1", a.get("y", 0)))
            x2, y2 = self._to_pt(frame, a.get("x2", 0), a.get("y2", 0))
            btn = a.get("button", "left")
            evs.append(self.backend.post("mouse_move", x=x1, y=y1))
            evs.append(self.backend.post("mouse_down", x=x1, y=y1, button=btn))
            evs.append(self.backend.post("mouse_move", x=x2, y=y2))
            evs.append(self.backend.post("mouse_up", x=x2, y=y2, button=btn))
        elif v == "scroll":
            px, py = self._to_pt(frame, a.get("x", 0), a.get("y", 0))
            evs.append(self.backend.post("scroll", x=px, y=py))
        elif v == "type":
            evs.append(self.backend.post("unicode", text=a.get("text", "")))
        elif v in ("el_press", "el_type", "el_focus"):
            return ExecResult(command=cmd, posted_t=t, error="element commands require the app client")
        elif v == "press":
            keys = list(a.get("keys") or [])
            for key in keys:
                evs.append(self.backend.post("key_down", key=key))
            for key in reversed(keys):
                evs.append(self.backend.post("key_up", key=key))
        elif v == "hold":
            if "mouse" in a or a.get("target") == "mouse":
                btn = a.get("button", "left")
                self.held.button = btn
                evs.append(self.backend.post("mouse_down", button=btn))
            elif key := a.get("key"):
                if key not in self.held.keys:
                    self.held.keys.append(key)
                evs.append(self.backend.post("key_down", key=key))
        elif v == "release":
            if a.get("all"):
                self.release_all()
            elif "mouse" in a or a.get("target") == "mouse":
                self.held.button = None
                evs.append(self.backend.post("mouse_up"))
            elif key := a.get("key"):
                if key in self.held.keys:
                    self.held.keys.remove(key)
                evs.append(self.backend.post("key_up", key=key))
        elif v == "open":
            opened_app = a.get("name") or a.get("app") or a.get("target")
        elif v == "copy":
            evs.append(self.backend.post("copy"))
        return ExecResult(
            command=cmd,
            events=evs,
            posted_t=t,
            injected=bool(evs),
            opened_app=opened_app,
        )

    def release_all(self) -> list[str]:
        return self.backend.release_all()
