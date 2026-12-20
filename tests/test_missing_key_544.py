"""#544: a model with no key fails every request with a clear macOS message."""

import asyncio
import json

from test_firstrun import _clear_keys, _send, _session

from freefall.audio.stt import make_stt, missing_key
from freefall.config import Config

SPEECH = b"\x00\x10\x00\xf0" * 80


async def _next_error(ws):
    async with asyncio.timeout(5):
        while True:
            ev = json.loads(await ws.recv())
            assert ev["type"] != "task.updated", ev
            if ev["type"] == "error":
                return ev["data"]


def test_typed_request_without_key_says_no_key_for_the_provider(monkeypatch):
    _clear_keys(monkeypatch)

    async def run():
        async with _session(Config(provider="openrouter:google/gemini-3.1-flash-lite", decider="local"), "dry-run") as (
            ws,
            s,
        ):
            await _send(ws, "input.text.append", text="open the Downloads folder in Finder")
            err = await _next_error(ws)
            assert err["code"] == "missing_key"
            assert err["message"][:40] == "No key for OpenRouter. Add it in Setting"
            assert "OPENROUTER_API_KEY" in err["message"]
            assert s.job is None and s.tasks.list() == []

    asyncio.run(run())


def test_spoken_request_without_key_says_no_key_not_speech_failure(monkeypatch):
    _clear_keys(monkeypatch)

    async def run():
        cfg = Config(provider="anthropic:claude-haiku-5-5", decider="local", stt="fake:open the Downloads folder")
        async with _session(cfg, "dry-run") as (ws, s):
            await s.listen(SPEECH)
            err = await _next_error(ws)
            assert err == {
                "code": "missing_key",
                "message": "No key for Anthropic. Add it in Settings > Models, or export ANTHROPIC_API_KEY=<your key>.",
            }
            assert s.job is None

    asyncio.run(run())


def test_keyless_local_model_is_not_refused(monkeypatch):
    _clear_keys(monkeypatch)

    async def run():
        async with _session(Config(provider="ollama:gemma4:e4b", decider="local"), "dry-run") as (_, s):
            s.require_key("ollama:gemma4:e4b")

    asyncio.run(run())


def test_voice_missing_key_message(monkeypatch):
    _clear_keys(monkeypatch)

    async def app_voice():
        cfg = Config(provider="fake:demo", decider="local", stt="openai:gpt-4o-mini-transcribe")
        async with _session(cfg, "dry-run") as (ws, s):
            await s.listen(SPEECH)
            return (await _next_error(ws))["message"]

    assert asyncio.run(app_voice()) == "No key for OpenAI speech. See Settings."
    assert not missing_key(make_stt("whisper-local", Config()))
    assert missing_key(make_stt("openai:gpt-4o-mini-transcribe", Config()))
