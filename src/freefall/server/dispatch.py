"""Per-run bridge from the streaming planner to the Hop.app WebSocket client."""

from __future__ import annotations

import asyncio
import base64
import math
import os
import sys
import uuid
from contextlib import suppress
from io import BytesIO

from PIL import Image, ImageChops, ImageStat

from .. import draw
from ..act.keys import normalize_key
from ..brain.loop import STOPPED_BEFORE_SEND, Brain
from ..clock import ActionTiming
from ..commands import COORD_VERBS, ELEMENT_REF_VERBS, MUTATING, Command, describe_command, parse_line
from ..elements import _clean_text
from ..redact import redact
from ..safety.gate import MODIFIER_KEYS, SafetyGate, _unside
from ..tasks.routines import Recording
from ..types import ExecResult, HeldState

CLIPBOARD_NOTICE = "I copied a picture to your clipboard. It replaced what you had copied before."
READS_ITS_FRAME = frozenset({"inspect"})
OPEN_KINDS = frozenset({"app", "folder", "url", "draft"})
MAX_RECOVERIES = 2
# Complete recovery instructions that fit on the companion's 40-character overlay.
WINDOW_COVERED = "Bring the target window to the front."
TARGET_MOVING = "The target kept changing. Try pausing."
FOCUS_REPORT_LAG_S = 1.2

VENDOR_NAMES = {
    "openrouter": "OpenRouter",
    "openai": "OpenAI",
    "anthropic": "Anthropic",
    "gemini": "Gemini",
    "deepseek": "DeepSeek",
}

RECOVERY_HINTS = {
    "no_frame_mapping": "that frame was no longer current, so the line did not run. Look at the new screenshot and act again.",
    "selection_unverified": "the select-all could not be confirmed, so nothing was replaced. Click the field and retype simply.",
    "replacement_unverified": "the new text could not be confirmed in the field. Check the screenshot and retype or click first.",
    "bad_command": "that line could not be run as written. Rewrite it using the command grammar with no extra arguments.",
    "ax_focus_failed": "the control refused keyboard focus, so nothing was typed or pressed. Click the field or use press #N.",
    "no_target_app": 'no app is receiving input yet. Write open "App name" or click inside one of its windows first.',
    "open_not_found": "no app or folder has that name on this Mac. Use the exact app name or an already-open app.",
    "off_target_app": "this session is limited to one app, so another app or folder cannot be opened.",
    "element_disabled": "that element is disabled right now. Check the screenshot for what must happen first.",
    "off_target_element": "that element is not in the app you are working in. Use the elements listed this turn.",
    "background_focus": "focusing that element would bring its app forward, which Background mode avoids. Click it by position or use type #N.",
}


def target(cmd, frame):
    if cmd.verb in ELEMENT_REF_VERBS:
        el = cmd.args["element"]
        return dict(x=el["x"] + el["w"] // 2, y=el["y"] + el["h"] // 2, display=frame.meta.get("display", 0))
    if cmd.verb not in COORD_VERBS:
        return None
    a = cmd.args
    return dict(x=a.get("x", a.get("x1")), y=a.get("y", a.get("y1")), display=frame.meta.get("display", 0))


def crop_png(frame, a):
    """`copy X Y W H`: clipped PNG crop as base64, or None when empty."""
    try:
        img = Image.open(BytesIO(frame.jpeg))
        box = (max(0, a["x"]), max(0, a["y"]), min(img.width, a["x"] + a["w"]), min(img.height, a["y"] + a["h"]))
        if box[2] - box[0] < 2 or box[3] - box[1] < 2:
            return None
        crop = img.crop(box).convert("RGB")
        buf = BytesIO()
        crop.save(buf, "PNG")
    except Exception:
        return None
    return dict(png=base64.b64encode(buf.getvalue()).decode("ascii"), width=crop.width, height=crop.height)


def stale(cmd, frame, latest, now):
    if cmd.verb in ELEMENT_REF_VERBS or cmd.verb in READS_ITS_FRAME:
        return False
    point = target(cmd, frame)
    if not point or latest is frame or now - frame.t <= 1.5:
        return False
    if (frame.width, frame.height, frame.meta.get("display")) != (
        latest.width,
        latest.height,
        latest.meta.get("display"),
    ):
        return True
    if frame.jpeg == latest.jpeg:
        return False
    x, y = point["x"], point["y"]
    u, v = cmd.args.get("x2", x), cmd.args.get("y2", y)
    box = (min(x, u) - 8, min(y, v) - 8, max(x, u) + 9, max(y, v) + 9)

    def crop_image(f):
        with Image.open(BytesIO(f.jpeg)) as im:
            return im.convert("RGB").crop(box)

    old = crop_image(frame)
    new = crop_image(latest)
    if old.size != new.size:
        return True
    stat = ImageStat.Stat(ImageChops.difference(old, new))
    if max(e[1] for e in stat.extrema) == 0:
        return False
    return max(stat.mean) > 4.0 or max(e[1] for e in stat.extrema) > 40


def _reported_name(name: str) -> str:
    k = name.strip().lower()
    if k.startswith("mouse"):
        return "mouse"
    return _unside(normalize_key(k) or k)


class WireGate(SafetyGate):
    def __init__(self, session, decider):
        self.s = session
        cfg = session.cfg
        live = session.mode != "dry-run"
        super().__init__(
            decider,
            live=live,
            confirm=self.ask,
            threshold=cfg.risk_threshold,
            timeout_s=cfg.risk_timeout_s,
            mode=cfg.risk_check if not live else "mutating",
            confirmations=getattr(session, "confirmations", True),
            fast_path=cfg.risk_fast_path,
            local_risk=cfg.risk_local,
            cache=getattr(session, "risk_cache", None) if cfg.risk_cache else None,
        )
        self.held = session.held
        self.line = session.typed_line

    def reported_held(self) -> set[str]:
        names = self.s.state.get("held") or []
        if not isinstance(names, list) or not all(isinstance(k, str) for k in names):
            return set(MODIFIER_KEYS)
        return {_reported_name(k) for k in names}

    def held_keys(self, held=()):
        return super().held_keys(set(held) | self.reported_held())

    def mouse_held(self, held=()):
        return super().mouse_held(set(held) | self.reported_held())

    async def ask(self, cmd, verdict):
        s = self.s
        key = uuid.uuid4().hex
        await s.label("Waiting for you")
        tgt = (
            verdict.reason.removeprefix("target is ")
            if verdict.reason.startswith("target is ")
            else (verdict.reason if verdict.reason.startswith("the focused element") else "")
        )
        what = f"{cmd.raw} ({tgt})" if tgt else describe_command(cmd)
        summary = " ".join(what.split())
        if verdict.reason == "multiline text presses Return" and "presses return" not in summary.lower():
            summary += " (presses Return)"
        approved = await s.request(
            key,
            "confirm.request",
            60,
            confirm_id=key,
            cmd_id=s.cmd_id,
            summary=summary + (" (held: " + ", ".join(sorted(self.held)) + ")" if self.held else ""),
            countdown_s=60,
        )
        await s.label("Working")
        return approved is True

    async def finalize(self, cmd, v):
        v = self.ordered_verdict(cmd, v)
        s = self.s
        await s.emit(
            "computer.safety.finished",
            cmd_id=s.cmd_id,
            outcome="block" if v.action == "deny" else v.action,
            risk=v.risk,
            reason=v.reason,
        )
        return await super().finalize(cmd, v)


class DryRunOnly(ValueError):
    MESSAGE = "The Demo model is scripted and runs in dry-run only. Pick a real model in Settings > Models."

    def __init__(self, message: str = MESSAGE):
        super().__init__(message)


class MissingKey(ValueError):
    def __init__(self, vendor: str, env: str, platform: str | None = None):
        self.vendor, self.env = vendor, env
        name = VENDOR_NAMES.get(vendor, vendor)
        if os.environ.get("FREEFALL_APP_KEYS") is not None:
            super().__init__(f"No key for {name}. Paste it in Settings > Models.")
        else:
            super().__init__(f"No key for {name}. Add it in Settings > Models, or export {env}=<your key>.")


def scripted(spec: str | None) -> bool:
    return (spec or "").partition(":")[0].strip().lower() == "fake"


class WireSink:
    def __init__(self, session, scripted: bool = False):
        self.s = session
        self.clock = session.clock
        self.held = HeldState()
        self.scripted = scripted
        self.clipboard_said = False
        self.stopping = lambda: False
        self.releasing = lambda: False
        self.last_observed: dict[str, str] = {}

    def release_all(self):
        self.held.keys.clear()
        self.held.buttons.clear()
        return []

    async def execute(self, cmd, frame):
        self.last_observed = {}
        s = self.s
        if self.scripted and not s.scripted_ok(s.mode):
            return ExecResult(cmd, error="dry_run_only")
        if cmd.verb == "say":
            await s.emit("say", text=cmd.args["text"])
        if cmd.verb == "task":
            await s.publish_tasks()
        s.validate_mode(s.mode)
        if await asyncio.to_thread(stale, cmd, frame, s.ring.newest(), s.clock.now()):
            return ExecResult(cmd, error="stale_target")
        if cmd.verb == "inspect":
            await s.emit("ink.draw", shape="rect", params=cmd.args, color="#4285ff", ttl_ms=1200)
        item = dict(cmd_id=s.cmd_id, line=cmd.raw, seq=frame.seq, frame_seq=frame.seq, mode=s.mode)
        if point := target(cmd, frame):
            item["target"] = point
        if cmd.verb == "copy":
            image = await asyncio.to_thread(crop_png, frame, cmd.args)
            if image is None:
                return ExecResult(cmd, error="bad_command: nothing to copy in that region")
            item["image"] = image
        if cmd.verb in ELEMENT_REF_VERBS:
            if cmd.args.get("table") is None:
                return ExecResult(cmd, error="no element table")
            item["element"] = dict(table=cmd.args["table"], n=cmd.args["el"])
            if cmd.args.get("ax_only"):
                item["ax_only"] = True
        decided = s.clock.now()
        await s.label("Working")
        if self.stopping():
            return ExecResult(cmd, error=STOPPED_BEFORE_SEND)
        if cmd.verb != "release" and not self.releasing() and s.frame_hold(frame) is not None:
            return ExecResult(cmd, error=s.held_message())
        s.sent_cmd_id = s.cmd_id
        reply = await s.request(s.cmd_id, "computer.commands", 30, cmds=[item])
        if not reply or reply.get("ok") is not True:
            return ExecResult(cmd, error=(reply or {}).get("error") or "no acknowledgement")
        if cmd.verb in MUTATING:
            acked = s.clock.now()
            s.acted.append((acked, cmd.verb, cmd.raw))
            s.action_times.append(
                dict(
                    line=cmd.raw,
                    frame_t=frame.t,
                    decided_t=decided,
                    posted_t=client_to_session(reply.get("at"), s.ring.newest()),
                    acked_t=acked,
                )
            )
        if cmd.verb == "copy" and s.mode != "dry-run" and not self.clipboard_said:
            self.clipboard_said = True
            await s.emit("say", text=CLIPBOARD_NOTICE)
        if cmd.verb == "scroll":
            s.last_scroll = (s.clock.now(), cmd.args["dx"], cmd.args["dy"])
        at = reply.get("at")
        client_t = (
            float(at) if isinstance(at, (int, float)) and not isinstance(at, bool) and math.isfinite(at) else None
        )
        result = ExecResult(cmd, posted_t=s.clock.now(), posted_client_t=client_t)
        observed = reply.get("observed")
        if cmd.verb == "open" and isinstance(observed, dict) and observed.get("open") in OPEN_KINDS:
            result.opened_kind = observed["open"]
        if isinstance(observed, dict):
            if s.mode == "background" and cmd.verb == "open" and result.opened_kind == "app":
                s.last_background_app = cmd.args["text"]
            elif s.mode == "background" and cmd.verb == "open" and result.opened_kind == "folder":
                s.last_background_app = "Finder"
            elif (
                s.mode == "background"
                and cmd.verb in ("click", "double", "right", "triple", "drag", "el_click", "el_type")
                and not s.target_app
            ):
                s.last_background_app = None
            elif (
                s.mode == "background"
                and cmd.verb == "open"
                and result.opened_kind in ("url", "draft")
                and not s.target_app
            ):
                s.last_background_app = None
            forwarded = {}
            for key in ("via", "role", "title", "focused"):
                val = observed.get(key)
                if val is None:
                    continue
                cleaned = _clean_text(str(val))
                if cleaned:
                    forwarded[key] = cleaned[:80]
            self.last_observed = forwarded
        return result


def _cmd_serial(cmd_id) -> int:
    if isinstance(cmd_id, str) and cmd_id.startswith("c_") and cmd_id[2:].isdigit() and len(cmd_id) <= 24:
        return int(cmd_id[2:])
    return 0


def recoverable(error, mode):
    if not isinstance(error, str) or mode not in ("background", "dry-run"):
        return None
    return RECOVERY_HINTS.get(error.split(":")[0].strip())


def client_to_session(at, frame):
    client_ts = frame.meta.get("client_ts") if frame is not None else None
    if not isinstance(at, (int, float)) or not isinstance(client_ts, (int, float)):
        return None
    return at + (frame.t - client_ts)


class SessionBrain(Brain):
    executor: WireSink
    recording: Recording | None = None
    _recoveries = 0
    stops_on_refused_line = False

    def __init__(self, *, executor: WireSink, **kwargs):
        super().__init__(executor=executor, **kwargs)
        executor.stopping = self._stopping
        executor.releasing = lambda: self._releasing

    def frontmost_app(self):
        name = self.executor.s.state.get("frontmost_app")
        return name if isinstance(name, str) else None

    def notes_app(self):
        return self.executor.s.target_app or self.frontmost_app()

    def clicks_keep_app(self):
        s = self.executor.s
        return bool(s.target_app) and s.mode == "background"

    async def front_bundle(self):
        s = self.executor.s
        bundle = s.state.get("frontmost_bundle")
        if not isinstance(bundle, str) or len(bundle) > 255 or self.client_focus() is None:
            return None
        focus = s.state.get("ax_focus")
        if not isinstance(focus, dict) or _cmd_serial(focus.get("after_cmd")) != s.serial:
            return None
        return bundle

    def _note_focus_moved(self):
        super()._note_focus_moved()
        s = self.executor.s
        s.focus_moved_t = self._focus_moved_t
        s.focus_moved_serial = s.serial

    def client_focus(self):
        s = self.executor.s
        f = s.state.get("ax_focus")
        if not isinstance(f, dict):
            return None
        after = _cmd_serial(f.get("after_cmd"))
        if after < getattr(s, "focus_moved_serial", 0) or after > s.serial:
            return None
        if getattr(s, "state_t", 0.0) < getattr(s, "focus_moved_t", 0.0) + FOCUS_REPORT_LAG_S:
            return None
        role, title, context = (_clean_text(f.get(k)) for k in ("role", "title", "context"))
        if not role:
            return None
        el = {"role": role[:64]}
        if title:
            el["title"] = title
        if context:
            el["dialog"] = context
        return el

    def _stop_reason(self, cmd, timing, error) -> str:
        if error:
            if str(error).partition(":")[0] == "background_click_unavailable":
                return WINDOW_COVERED
            detail = " ".join(redact(str(error)).split())[:160]
            return f"{cmd.verb} failed: {detail}" if detail else f"{cmd.verb} failed"
        if timing.extra.get("verdict") == "deny":
            detail = " ".join(redact(str(timing.extra.get("verdict_reason") or "refused")).split())[:160]
            return f"{cmd.verb} denied: {detail}" if detail else f"{cmd.verb} denied"
        return "command failed or denied"

    async def _dispatch(self, cmd, timing, frame, assessment=None, plan=None):
        if self.refuses(cmd):
            return await Brain._dispatch(self, cmd, timing, frame, assessment, plan)
        s = self.executor.s
        if (self.interrupted.is_set() or self.killswitch.stopped) and not self._releasing:
            self._not_run(cmd)
            if assessment:
                assessment.cancel()
            return
        if self.refuses_draw(cmd, timing, assessment):
            return
        if self.skips_past_stroke_limit(cmd, timing, assessment):
            return
        self.executor.held.keys = set(s.state.get("held", []))
        s.serial += 1
        s.cmd_id = f"c_{s.serial:012d}"
        preview = target(cmd, frame) if cmd.verb in MUTATING and cmd.verb != "copy" else None
        cmd_id = s.cmd_id
        if preview:
            await s.emit("computer.safety.started", cmd_id=cmd_id, target=preview, frame_seq=frame.seq)
        else:
            await s.emit("computer.safety.started", cmd_id=cmd_id)
        try:
            await super()._dispatch(cmd, timing, frame, assessment, plan)
        finally:
            if preview and s.sent_cmd_id != cmd_id:
                with suppress(Exception):
                    await s.emit("computer.safety.finished", cmd_id=cmd_id, withdrawn=True)
        timing.extra["cmd_id"] = s.cmd_id
        await self.report(timing)
        if timing.extra.get("repeat_skipped") or timing.extra.get("skipped"):
            return
        error = timing.extra.get("error")
        if error and (cmd.verb in draw.ALL_DRAW_VERBS or cmd.verb in READS_ITS_FRAME):
            return
        if error or timing.extra.get("verdict") == "deny":
            self._done_summary = None
            self._refused_turn = True
            self.interrupt("command rejected")
            if str(error).partition(":")[0] == "stale_target":
                # Video frames can keep changing even when no click lands.
                # Bound these retries independently of pixel differences.
                if self._recoveries >= MAX_RECOVERIES:
                    self.killswitch.trigger(TARGET_MOVING)
                    return
                self._recoveries += 1
                self.feedback.append(
                    f"{cmd.as_written} did not run (stale_target). Locate the control on the new screen. "
                    "Prefer a listed #N or a known shortcut. If the target keeps moving, ask the user to pause it."
                )
                print(
                    f"task step refused: {cmd.verb} stale_target, replan {self._recoveries}",
                    file=sys.stderr,
                    flush=True,
                )
                if not await s.ring.wait_for(lambda f: f.seq > frame.seq, 5):
                    self.killswitch.trigger("no fresh frame")
            elif (hint := recoverable(error, s.mode)) and self._recoveries < MAX_RECOVERIES:
                self._recoveries += 1
                self.feedback.append(f"{cmd.raw} did not run ({error.split(':')[0]}): {hint}")
                print(
                    f"task step refused, planner told: {self._stop_reason(cmd, timing, error)}",
                    file=sys.stderr,
                    flush=True,
                )
            else:
                why = self._stop_reason(cmd, timing, error)
                print(f"task stopped: {why}", file=sys.stderr, flush=True)
                self.killswitch.trigger(why)
        elif cmd.verb == "note":
            await s.publish_tasks()
        elif cmd.verb in MUTATING:
            self._recoveries = 0
            if self.recording is not None and timing.extra.get("verdict") in ("allow", "confirm"):
                hit = None
                if cmd.verb in COORD_VERBS:
                    x, y = ("x1", "y1") if cmd.verb == "drag" else ("x", "y")
                    hit = self._hit(cmd.args[x], cmd.args[y])
                self.recording.acknowledge(cmd, hit)

    async def report(self, timing):
        cmd_id = timing.extra.get("cmd_id")
        if cmd_id is None:
            return
        c = timing.clocks()
        await self.executor.s.emit(
            "clock.report",
            cmd_id=cmd_id,
            obs=c["observation"],
            net=c["transport"],
            inf=c["inference"],
            line=c["line"],
            disp=c["dispatch"],
            app=c["app_response"],
            fb=c["feedback"],
        )

    async def report_updates(self):
        for t in self.timings:
            if t.app_response_t is not None and t.extra.get("reported") != (t.app_response_t, t.feedback_t):
                await self.report(t)
                t.extra["reported"] = (t.app_response_t, t.feedback_t)

    async def _turn(self, turn: int, hold: asyncio.Event | None = None) -> tuple[int, bool]:
        result = await super()._turn(turn, hold)
        await self.report_updates()
        return result

    async def run(self, task):
        result = await super().run(task)
        await self.report_updates()
        return result

    async def raw(self, lines):
        frame = self.ring.newest()
        if not frame or not lines:
            raise ValueError("need a frame and at least one command")
        table = await self.elements.wait_for(frame.seq, frame.width, frame.height) if self.elements else None
        commands: list[Command] = []
        for line in lines:
            parsed = parse_line(line, width=frame.width, height=frame.height, elements=table)
            if not isinstance(parsed, Command) or "\n" in line or "\r" in line:
                raise ValueError("invalid command batch")
            commands.append(parsed)
        self.task = "Direct commands"
        self._planned_held = set(self.gate.held)
        with self.acting():
            try:
                for i, cmd in enumerate(commands, 1):
                    if self.elements:
                        newest = self.ring.newest() or frame
                        self.table = await self.elements.wait_for(newest.seq, frame.width, frame.height)
                    t = self.clock.now()
                    await self._dispatch(cmd, ActionTiming(1, i, cmd.raw, frame.t, t, t, t, t), frame)
                    last = self.timings[-1].extra if self.timings else {}
                    if self.interrupted.is_set() or last.get("verdict") == "deny" and not last.get("soft"):
                        break
            finally:
                await self._let_go_bounded("direct commands ended")
        return self.confirmed

    async def _release_after_stalled_move(self):
        s = self.executor.s
        frame = self.ring.newest()
        if frame is None:
            return
        s.serial += 1
        s.cmd_id = f"c_{s.serial:012d}"
        item = dict(cmd_id=s.cmd_id, line="release mouse", seq=frame.seq, frame_seq=frame.seq, mode=s.mode)
        await s.emit("computer.commands", cmds=[item])
