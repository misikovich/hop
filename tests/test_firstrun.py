"""First-run helpers: doctor fixes in plain words, serve fallbacks, the no-key demo."""

import asyncio
import json
from contextlib import asynccontextmanager
from io import BytesIO

from PIL import Image

import pytest

from ws_test_server import APP_OWNER_TOKEN, owner_fields, socket_dir, ws_connection

from freefall.cli import (
    build_parser,
    exit_with_app,
    main,
    serve_notes,
)
from freefall.commands import Command, parse_all, parse_line
from freefall.config import Config
from freefall.providers import get_provider
from freefall.providers.fake import DEMO_SCRIPT
from freefall.server import Hub
from freefall.server.dispatch import DryRunOnly, WireSink
from freefall.server.session import HEADER, Session

FAKE_OR_KEY = "sk-or-v1-" + "x" * 24  # synthetic, built at runtime
ALL_OK = [
    ("Screen Recording", "ok", ""),
    ("Input Monitoring", "ok", ""),
    ("Post events", "ok", ""),
    ("Accessibility", "ok", ""),
    ("Microphone", "ok", ""),
]


def _clear_keys(monkeypatch):
    for name in (
        "OPENAI_API_KEY",
        "ANTHROPIC_API_KEY",
        "CLAUDE_API_KEY",
        "GEMINI_API_KEY",
        "GOOGLE_API_KEY",
        "OPENROUTER_API_KEY",
        "DEEPSEEK_API_KEY",
        "TYPESAFE_API_KEY",
    ):
        monkeypatch.delenv(name, raising=False)


def test_serve_falls_back_to_local_decider(monkeypatch):
    _clear_keys(monkeypatch)
    cfg = Config(provider="fake:demo", decider="openai:gpt-6-luna")
    notes = serve_notes(cfg)
    assert cfg.decider == "local" and "offline" in notes[0]
    # public #1250: the speech-to-text without its key is off too, said once.
    assert cfg.stt == "off" and len(notes) == 2 and "push to talk is off" in notes[1]
    cfg = Config(provider="openrouter:google/gemini-3.1-flash-lite", decider="local")
    assert any("OPENROUTER_API_KEY" in n for n in serve_notes(cfg))


@pytest.mark.parametrize("env", ["OPENAI_API_KEY", "TEST_OPENAI_KEY", None])
def test_openai_responses_key(monkeypatch, env):
    _clear_keys(monkeypatch)
    provider = "openai-responses:test"
    cfg = Config(provider=provider, decider=f"openai:{provider.split(':', 1)[1]}")
    if env == "TEST_OPENAI_KEY":
        cfg.set_key_env("openai", env)
    if env:
        monkeypatch.setenv(env, "synthetic-key")

    notes = "\n".join(serve_notes(cfg))
    assert "synthetic-key" not in notes
    if env:
        assert f"uses {env}" in notes
    else:
        assert cfg.decider == "local"
        assert "needs OPENAI_API_KEY" in notes


def test_serve_dictates_with_deepseek_only_when_it_is_the_planner(monkeypatch):
    _clear_keys(monkeypatch)
    monkeypatch.setenv("DEEPSEEK_API_KEY", "x")
    cfg = Config(provider="deepseek:deepseek-flash", decider="local")
    assert any("deepseek:asr" in n for n in serve_notes(cfg)) and cfg.stt == "deepseek:asr"
    other = Config(provider="fake:demo", decider="local")  # voice never goes to a vendor the app did not name
    serve_notes(other)
    assert other.stt == "off"  # no OpenAI key: off, not DeepSeek (public #1250)
    monkeypatch.setenv("OPENAI_API_KEY", "x")
    cfg = Config(provider="deepseek:deepseek-flash", decider="local")
    serve_notes(cfg)
    assert cfg.stt == Config().stt


def test_serve_says_where_the_key_came_from(monkeypatch):
    _clear_keys(monkeypatch)
    monkeypatch.setenv("OPENROUTER_API_KEY", FAKE_OR_KEY)
    monkeypatch.setenv("FREEFALL_APP_KEYS", "OPENROUTER_API_KEY")
    notes = serve_notes(Config(provider="openrouter:x/y", decider="local"))
    assert notes[-1] == "model openrouter:x/y uses OPENROUTER_API_KEY, from Hop.app (Keychain)"
    assert len(notes) == 2 and "push to talk is off" in notes[0]  # no OpenAI key for speech (public #1250)
    assert not any("sk-or" in n for n in notes)
    monkeypatch.delenv("FREEFALL_APP_KEYS")
    assert serve_notes(Config(provider="openrouter:x/y", decider="local"))[-1].endswith("from this environment")


def test_serve_without_key_says_who_should_supply_it(monkeypatch):
    _clear_keys(monkeypatch)
    monkeypatch.setenv("FREEFALL_APP_KEYS", "")  # started by the app, nothing saved
    assert "not saved in Hop.app" in serve_notes(Config(provider="openrouter:x/y", decider="local"))[-1]
    monkeypatch.delenv("FREEFALL_APP_KEYS")  # started by hand
    monkeypatch.setattr("sys.platform", "darwin")
    note = serve_notes(Config(provider="openrouter:x/y", decider="local"))[-1]
    assert "export OPENROUTER_API_KEY=" in note and "reach only the brain the app starts" in note


class _Run:
    def __init__(self, provider, has_key):
        self.provider, self.has_key, self.calls = provider, has_key, []

    def __call__(self, argv):
        from types import SimpleNamespace

        self.calls.append(argv)
        if argv[0].endswith("defaults"):
            return SimpleNamespace(returncode=0 if self.provider else 1, stdout=(self.provider or "") + "\n")
        return SimpleNamespace(returncode=0 if self.has_key else 44, stdout="")


def test_brain_exits_when_the_app_closes_its_stdin(monkeypatch):
    import os
    import signal
    import threading

    fired = threading.Event()
    monkeypatch.setattr(os, "kill", lambda pid, sig: fired.set() if sig == signal.SIGTERM else None)
    r, w = os.pipe()
    exit_with_app(os.fdopen(r, "rb"))
    assert not fired.wait(0.2)  # the app is still there
    os.close(w)  # the app went away
    assert fired.wait(2)


def test_serve_parser_accepts_provider_flags():
    args = build_parser().parse_args(["serve", "--port", "9999", "--provider", "fake:demo", "--decider", "local"])
    assert args.port == 9999 and args.provider == "fake:demo"


def test_demo_script_is_valid_and_harmless():
    parsed = parse_all(DEMO_SCRIPT, width=1280, height=800)
    assert all(isinstance(p, Command) for p in parsed), parsed
    assert [p.verb for p in parsed] == ["say", "move", "click", "type", "done"]
    assert get_provider("fake:demo", Config()).scripts == [DEMO_SCRIPT]


def _frame(seq=1):
    buf = BytesIO()
    Image.new("RGB", (1280, 800), "white").save(buf, "JPEG")
    return HEADER.pack(1, 0.5, seq) + buf.getvalue()


async def _send(ws, kind, **data):
    await ws.send(json.dumps(dict(type=kind, data=data)))


def test_demo_runs_end_to_end_in_dry_run():
    """What the app's "Try a dry run" button does, with no key and no network."""

    async def run():
        hub = Hub(Config(provider="fake:demo", decider="local"))
        with socket_dir() as tmp:
            async with ws_connection(hub.websocket, tmp + "/ws") as ws:
                await _send(ws, "session.create", mode="dry-run", modes=["dry-run"])
                await ws.send(_frame())
                await _send(ws, "input.text.append", text="show me a dry run")
                lines, said = [], []
                async with asyncio.timeout(10):
                    while True:
                        ev = json.loads(await ws.recv())
                        d = ev["data"]
                        if ev["type"] == "computer.commands":
                            for c in d["cmds"]:
                                lines.append(c["line"])
                                await _send(
                                    ws, "computer.command.results", results=[dict(cmd_id=c["cmd_id"], at=1, ok=True)]
                                )
                        elif ev["type"] == "say":
                            said.append(d["text"])
                        elif ev["type"] == "error":
                            raise AssertionError(d)
                        elif ev["type"] == "task.updated" and d["state"] in ("done", "stopped"):
                            assert d["state"] == "done", d
                            break
                return lines, said

    lines, said = asyncio.run(run())
    assert any(line.startswith("click") for line in lines)
    assert any(line.startswith("type") for line in lines)


@asynccontextmanager
async def _session(cfg, mode):
    hub = Hub(cfg, owner_token=APP_OWNER_TOKEN)  # the app that started the brain
    with socket_dir() as tmp:
        async with ws_connection(hub.websocket, tmp + "/ws") as ws:
            await _send(
                ws,
                "session.create",
                mode=mode,
                modes=["dry-run", "background"],
                **owner_fields(),
            )
            await ws.send(_frame())
            async with asyncio.timeout(5):
                while not hub.sessions:
                    await asyncio.sleep(0.01)
            yield ws, next(iter(hub.sessions))


def test_scripted_model_never_acts_outside_dry_run():
    """Demo picked: the scripted click and typing must not reach a real app."""

    async def run():
        async with _session(Config(provider="fake:demo", decider="local"), "background") as (ws, s):
            await _send(ws, "input.text.append", text="hi")
            async with asyncio.timeout(5):
                while True:
                    ev = json.loads(await ws.recv())
                    assert ev["type"] != "computer.commands", ev
                    if ev["type"] == "error":
                        assert ev["data"]["code"] == "dry_run_only", ev
                        assert "dry-run only" in ev["data"]["message"]
                        break
            with pytest.raises(DryRunOnly):
                await s.start("hi", mode="background")
            assert s.job is None and s.mode == "background"

    asyncio.run(run())


def test_per_task_scripted_provider_refused_outside_dry_run():
    async def run():
        async with _session(Config(provider="openrouter:some/model", decider="local"), "background") as (_, s):
            with pytest.raises(DryRunOnly):
                await s.start("hi", provider="fake:demo")
            assert s.job is None

    asyncio.run(run())


def test_scripted_sink_refuses_each_line_outside_dry_run():
    """Defence in depth: even if the mode changed mid-task, scripted lines stay unsent."""
    s = Session(Config())
    s.mode = "background"
    res = asyncio.run(WireSink(s, scripted=True).execute(parse_line("click 640 360"), None))
    assert res.error == "dry_run_only"
    s.tasks.close()


def test_serve_explains_a_busy_port_on_any_platform(monkeypatch, capsys):
    import errno

    import freefall.server as server

    async def busy(*args, **kwargs):
        raise OSError(errno.EADDRINUSE, "address already in use")

    monkeypatch.setattr(server, "serve", busy)
    assert main(["serve", "--port", "8799", "--provider", "fake:demo"]) == 2
    assert "port 8799 is already in use" in capsys.readouterr().err


def test_voice_that_stays_on_this_mac_is_never_moved_to_deepseek(monkeypatch):
    """whisper-local needs no key, so the DeepSeek dictation fallback never
    replaces it: the audio stays on this Mac even with DeepSeek as the planner."""
    _clear_keys(monkeypatch)
    monkeypatch.setenv("DEEPSEEK_API_KEY", "x")
    cfg = Config(provider="deepseek:deepseek-flash", decider="local", stt="whisper-local")
    notes = serve_notes(cfg)
    assert cfg.stt == "whisper-local" and not any("deepseek:asr" in n for n in notes)
    # No DeepSeek key: DeepSeek is not used for anything, voice included.
    monkeypatch.delenv("DEEPSEEK_API_KEY")
    cfg = Config(provider="deepseek:deepseek-flash", decider="local")
    serve_notes(cfg)
    assert cfg.stt == "off"  # nor OpenAI without its key (public #1250)
