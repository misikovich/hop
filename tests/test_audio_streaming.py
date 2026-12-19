"""Tests for streaming STT language, partial callbacks, connect-only timeout, and EarlyTranscriber pause."""

from __future__ import annotations

import ast
import asyncio
import json
from contextlib import asynccontextmanager
from pathlib import Path

from websockets.asyncio.server import serve

from freefall.audio.early import EarlyTranscriber
from freefall.audio.streaming import OpenAIRealtimeTranscription

RATE = 24_000


def _voiced(ms: int) -> bytes:
    return b"\x00\x10\x00\xf0" * (RATE * ms // 1000 // 2)


def _quiet(ms: int) -> bytes:
    return b"\x00\x00" * (RATE * ms // 1000)


class _CountingSTT:
    name = "fake:counting"

    def __init__(self, text: str = "ok"):
        self.text = text
        self.calls: list[int] = []

    async def transcribe(self, pcm: bytes, _rate: int) -> str:
        self.calls.append(len(pcm))
        return self.text


@asynccontextmanager
async def _realtime_server(handler):
    async with serve(handler, "127.0.0.1", 0) as server:
        port = server.sockets[0].getsockname()[1]
        yield f"http://127.0.0.1:{port}/v1"


def test_streaming_turn_forwards_language_and_fires_on_partial():
    async def run(language: str):
        seen: dict = {}
        partials: list[str] = []

        async def on_partial(text: str) -> None:
            partials.append(text)

        async def handler(ws):
            await ws.send(json.dumps({"type": "session.created", "session": {"id": "s1"}}))
            seen["update"] = json.loads(await ws.recv())
            await ws.send(json.dumps({"type": "session.updated"}))
            while True:
                event = json.loads(await ws.recv())
                if event["type"] == "input_audio_buffer.commit":
                    break
            # One delta buffered before committed, one emitted right after.
            await ws.send(
                json.dumps(
                    {
                        "type": "conversation.item.input_audio_transcription.delta",
                        "item_id": "item_1",
                        "delta": "open ",
                    }
                )
            )
            await ws.send(json.dumps({"type": "input_audio_buffer.committed", "item_id": "item_1"}))
            await ws.send(
                json.dumps(
                    {
                        "type": "conversation.item.input_audio_transcription.delta",
                        "item_id": "item_1",
                        "delta": "safari",
                    }
                )
            )
            await ws.send(
                json.dumps(
                    {
                        "type": "conversation.item.input_audio_transcription.completed",
                        "item_id": "item_1",
                        "transcript": "open safari",
                    }
                )
            )

        async with _realtime_server(handler) as base:
            stt = OpenAIRealtimeTranscription("gpt-live-transcribe", "test-key", base, language=language)
            turn = stt.streaming_turn(RATE, on_partial=on_partial)
            turn.feed(_voiced(120), bytearray())
            text = await turn.take()
        return text, seen["update"]["session"]["audio"]["input"]["transcription"], partials

    text, transcription, partials = asyncio.run(run("es"))
    assert text == "open safari"
    assert transcription == {"model": "gpt-live-transcribe", "language": "es"}
    assert partials == ["open ", "open safari"]

    _, auto_transcription, _ = asyncio.run(run(""))
    assert auto_transcription == {"model": "gpt-live-transcribe"}


def test_streaming_turn_connect_timeout_does_not_wrap_audio_loop():
    source = Path(__file__).resolve().parents[1] / "src/freefall/audio/streaming.py"
    tree = ast.parse(source.read_text(encoding="utf-8"))
    run_fn = next(
        node
        for node in ast.walk(tree)
        if isinstance(node, ast.AsyncFunctionDef) and node.name == "_run"
    )
    timeout_nodes: list[ast.AsyncWith] = []
    for node in ast.walk(run_fn):
        if isinstance(node, ast.AsyncWith):
            for item in node.items:
                expr = item.context_expr
                if (
                    isinstance(expr, ast.Call)
                    and isinstance(expr.func, ast.Attribute)
                    and expr.func.attr == "timeout"
                ):
                    timeout_nodes.append(node)
    assert timeout_nodes, "expected handshake timeout in _run"
    for node in timeout_nodes:
        has_queue_get = any(
            isinstance(sub, ast.Attribute)
            and sub.attr == "get"
            and isinstance(sub.value, ast.Name)
            and sub.value.id == "queue"
            for sub in ast.walk(node)
        )
        assert not has_queue_get, "asyncio.timeout must not wrap queue.get() audio streaming"


def test_early_transcriber_default_pause_ms_is_400():
    async def run():
        stt = _CountingSTT()
        early = EarlyTranscriber(stt, RATE)
        assert early.pause_ms == 400
        audio = bytearray()
        for chunk in (_voiced(600), _quiet(300)):
            for i in range(0, len(chunk), 960):
                piece = chunk[i : i + 960]
                audio.extend(piece)
                early.feed(piece, audio)
        # 300 ms breath must not trigger a premature local ONNX run.
        assert early.stats.started == 0
        # Continuing quiet past 400 ms triggers the early run.
        tail = _quiet(150)
        for i in range(0, len(tail), 960):
            piece = tail[i : i + 960]
            audio.extend(piece)
            early.feed(piece, audio)
        assert early.stats.started == 1
        assert await early.take() == "ok"

    asyncio.run(run())
