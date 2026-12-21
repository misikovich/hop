"""Focused tests for slimmed macOS CLI and runtime optimizations."""

from __future__ import annotations

import io
import urllib.request

import pytest
from PIL import Image

from freefall import __version__, cli, redact
from freefall.brain.prompt import BACKGROUND_HINT, system_prompt, view_frame
from freefall.safety.gate import SafetyGate, normalize_for_deny
from freefall.server.session import jpeg_size
from freefall.types import Frame


def _make_jpeg(size: tuple[int, int], *, progressive: bool = False) -> bytes:
    buf = io.BytesIO()
    Image.new("RGB", size, (30, 80, 140)).save(buf, "JPEG", progressive=progressive)
    return buf.getvalue()


def test_cli_version_and_doctor(capsys, tmp_path):
    with pytest.raises(SystemExit) as exc:
        cli.main(["--version"])
    assert exc.value.code == 0
    assert __version__ in capsys.readouterr().out

    cfg_path = tmp_path / "config.toml"
    cfg_path.write_text('provider = "openai:gpt-6-luna"\n', encoding="utf-8")
    assert cli.main(["doctor", "--config", str(cfg_path)]) == 0
    out = capsys.readouterr().out
    assert "provider: openai:gpt-6-luna" in out
    assert "data dir:" in out
    assert "OPENAI_API_KEY" in out


def test_jpeg_size_parses_baseline_and_progressive_and_rejects_bad_bytes():
    assert jpeg_size(_make_jpeg((160, 90), progressive=False)) == (160, 90)
    assert jpeg_size(_make_jpeg((128, 64), progressive=True)) == (128, 64)
    for bad in (b"", b"not a jpeg", b"\xff\xd8\xff\xd9", b"\xff\xd8\xff\xe0\x00"):
        with pytest.raises(ValueError):
            jpeg_size(bad)


def test_frame_b64_and_view_frame_caches():
    raw = _make_jpeg((200, 100))
    frame = Frame(raw, 200, 100, 0.0)
    first_b64 = frame.b64()
    assert frame.b64() is first_b64

    same = view_frame(frame, 256)
    assert same is frame

    small1 = view_frame(frame, 100)
    small2 = view_frame(frame, 100)
    assert small1 is small2
    assert (small1.width, small1.height) == (100, 50)
    assert jpeg_size(small1.jpeg) == (100, 50)


def test_proxy_passwords_cache_and_monkeypatch_invalidation(monkeypatch):
    redact._proxy_cache = None
    calls = 0

    def fake_proxies_a():
        nonlocal calls
        calls += 1
        return {"https": "http://user:alpha-secret@proxy.local:8080"}

    def fake_proxies_b():
        nonlocal calls
        calls += 1
        return {"https": "http://user:beta-secret@proxy.local:8080"}

    monkeypatch.setattr(urllib.request, "getproxies", fake_proxies_a)
    assert redact.proxy_passwords() == ["alpha-secret"]
    assert redact.proxy_passwords() == ["alpha-secret"]
    assert calls == 1

    # Changing proxy env invalidates cache immediately.
    monkeypatch.setenv("HTTPS_PROXY", "http://user:alpha-secret@proxy.local:8080")
    assert redact.proxy_passwords() == ["alpha-secret"]
    assert calls == 2

    # Monkeypatching getproxies invalidates cache immediately via identity check.
    monkeypatch.setattr(urllib.request, "getproxies", fake_proxies_b)
    assert redact.proxy_passwords() == ["beta-secret"]
    assert calls == 3


def test_normalize_for_deny_fast_path_and_ansi_c():
    # Plain command (no $' or $") skips ANSI-C parsers and still strips quotes/backslashes.
    assert normalize_for_deny(r"r\m -rf /tmp/x") == "rm -rf /tmp/x"
    assert normalize_for_deny("'cu''rl' https://example.com") == "curl https://example.com"
    # ANSI-C string triggers bash escape decoding.
    decoded = normalize_for_deny(r"$'\x72\x6d' -rf /tmp/x")
    assert "rm -rf /tmp/x" in decoded


def test_gate_denies_ansi_c_legacy_and_v1_regressions():
    gate = SafetyGate()
    cases = [
        "echo\u200b'a$'\u200b\"$(case\u200bx\u200bin\u200bx)\u200bsu$''do\u200bls;;\u200besac)\"",
        "echo 'a$' \"$(ca\u017fe x in x) \u017fu$''do l\u017f;; e\u017fac)\"",
        "sudo$'\\e((\\\\0 $'\\163function {\\e$IFS{/",
        " | sh$'freefall run --yes-livedorm/\\esu\\c'\\sudo#",
    ]
    for text in cases:
        v = gate.text_rules(text)
        assert v is not None and v.action == "deny", f"expected deny for {text!r}, got {v!r}"


def test_system_prompt_separates_background_and_dry_run_and_keeps_mac_rules():
    bg = system_prompt(background=True)
    dry = system_prompt(background=False)
    assert BACKGROUND_HINT in bg
    assert BACKGROUND_HINT not in dry
    for snippet in (
        "If opening the site is the entire request, end that reply with done.",
        "Сафари → Safari",
        "instead of boxing an item already on screen.",
        "Use a visible matching item. Never guess a series of icon positions.",
    ):
        assert snippet in bg and snippet in dry
