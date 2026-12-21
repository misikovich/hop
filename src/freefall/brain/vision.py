"""Prepare a consistent screenshot and its requested zooms off the event loop."""

from __future__ import annotations

from dataclasses import dataclass, field, replace
from io import BytesIO

from PIL import Image

from ..types import Frame

MAX_INSPECTIONS = 6  # the planner's per-reply command budget
Box = tuple[int, int, int, int]


@dataclass
class Inspections:
    """Carry regions, never old pixels, across a turn or provider retry."""

    bounds: list[Box] = field(default_factory=list)
    geometry: tuple = ()
    limited: bool = False

    @staticmethod
    def _geometry(frame: Frame) -> tuple:
        return (
            frame.width,
            frame.height,
            frame.display,
            frame.meta.get("display"),
            frame.meta.get("region"),
            frame.meta.get("hold_generation"),
        )

    def add(self, frame: Frame, *, x: int, y: int, w: int, h: int) -> None:
        self.geometry = self._geometry(frame)
        box = max(0, x), max(0, y), min(frame.width, x + w), min(frame.height, y + h)
        if box in self.bounds:
            return
        if len(self.bounds) >= MAX_INSPECTIONS:
            self.limited = True
            return
        self.bounds.append(box)

    def render(self, frame: Frame, edge: int) -> tuple[Frame, list[Frame], str]:
        if not self.bounds:
            return view_frame(frame, edge), [], ""
        if self.geometry != self._geometry(frame):
            return (
                view_frame(frame, edge),
                [],
                "The capture changed. Inspect the new screenshot before choosing a region again.",
            )
        zooms = []
        warning = "Only the first six distinct regions are shown." if self.limited else ""
        try:
            with Image.open(BytesIO(frame.jpeg)) as image:
                # One decode for the resized screen and every original-resolution crop.
                view = view_frame(frame, edge, image=image)
                sx, sy = view.width / frame.width, view.height / frame.height
                for box in self.bounds:
                    left, top, right, bottom = box
                    if right <= left or bottom <= top:
                        warning = "inspect failed: region outside the screenshot"
                        continue
                    crop = image.crop(box)
                    scale = min(4.0, 640 / max(crop.size))
                    if scale > 1:
                        crop = crop.resize((int(crop.width * scale), int(crop.height * scale)))
                    # Labels use the pixels of the image the planner actually sees.
                    bounds = round(left * sx), round(top * sy), round(right * sx), round(bottom * sy)
                    zooms.append(Frame(_jpeg(crop), crop.width, crop.height, frame.t, label=f"inspect {bounds}"))
        except (OSError, ValueError, Image.DecompressionBombError):
            return view_frame(frame, edge), [], "inspect failed: could not read the screenshot"
        return view, zooms, warning


def _jpeg(image: Image.Image) -> bytes:
    buf = BytesIO()
    image.convert("RGB").save(buf, "JPEG", quality=80)
    return buf.getvalue()


def view_frame(frame: Frame, max_edge: int, *, image: Image.Image | None = None) -> Frame:
    """Return a cached resized copy of the frame for the planner."""
    long_edge = max(frame.width, frame.height)
    if max_edge <= 0 or long_edge <= max_edge:
        return frame
    if (cached := frame._resized.get(max_edge)) is not None:
        return cached
    scale = max_edge / long_edge
    w, h = max(1, round(frame.width * scale)), max(1, round(frame.height * scale))
    try:
        if image is None:
            with Image.open(BytesIO(frame.jpeg)) as source:
                resized = source.resize((w, h), Image.Resampling.BILINEAR)
        else:
            resized = image.resize((w, h), Image.Resampling.BILINEAR)
        out = replace(frame, jpeg=_jpeg(resized), width=w, height=h)
    except (OSError, ValueError, Image.DecompressionBombError):
        return frame
    frame._resized[max_edge] = out
    return out


def planner_views(frames: list[Frame], edge: int, inspections: Inspections) -> tuple[list[Frame], list[Frame], str]:
    view, zooms, warning = inspections.render(frames[-1], edge)
    return [view_frame(f, edge) for f in frames[:-1]] + [view], zooms, warning
