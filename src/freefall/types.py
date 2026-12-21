"""Shared value types used across providers, deciders, capture and the brain.

Kept dependency-free so every module (and every provider adapter) can import it.
"""

from __future__ import annotations

import base64
from dataclasses import dataclass, field
from typing import Any, Literal


@dataclass
class Message:
    """One chat message. `content` is plain text; images travel separately."""

    role: Literal["system", "user", "assistant"]
    content: str


@dataclass
class DisplayGeometry:
    """Where a captured display sits in global screen space."""

    display_id: int
    x: float
    y: float
    width_pt: float
    height_pt: float
    scale: float = 2.0  # backing pixels per point (Retina = 2)
    is_main: bool = True


@dataclass
class Frame:
    """One captured, downscaled, JPEG-encoded screen frame."""

    jpeg: bytes
    width: int  # screenshot pixel space the model sees (<= 1280 long edge)
    height: int
    t: float  # session clock seconds at capture
    seq: int = 0
    display: DisplayGeometry | None = None
    changed: bool = True  # passed the change gate
    diff: float = 0.0  # change score vs previous kept frame (0..255)
    label: str = ""
    meta: dict[str, Any] = field(default_factory=dict)
    _b64: str | None = field(default=None, init=False, repr=False, compare=False)
    _resized: dict[int, Frame] = field(default_factory=dict, init=False, repr=False, compare=False)

    @property
    def mime(self) -> str:
        return "image/jpeg"

    def b64(self) -> str:
        if self._b64 is None:
            self._b64 = base64.b64encode(self.jpeg).decode("ascii")
        return self._b64

    def data_url(self) -> str:
        return f"data:image/jpeg;base64,{self.b64()}"


@dataclass
class ToolSpec:
    """Function/tool description for Live backends."""

    name: str
    description: str
    parameters: dict[str, Any] = field(default_factory=dict)


@dataclass
class HeldState:
    """Keys and mouse buttons held by the session, released on stop/cancel."""

    keys: set[str] = field(default_factory=set)
    buttons: set[str] = field(default_factory=set)

    def describe(self) -> str:
        items = sorted(self.keys) + [f"mouse:{b}" for b in sorted(self.buttons)]
        return ", ".join(items) if items else "none"


@dataclass
class ExecResult:
    """Result of executing one validated command on the connected client."""

    command: Any
    events: list[Any] = field(default_factory=list)
    posted_t: float | None = None
    posted_client_t: float | None = None
    injected: bool = False
    error: str | None = None
    opened_app: str | None = None
    opened_kind: str | None = None
