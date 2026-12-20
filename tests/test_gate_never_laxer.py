"""macOS safety gate never-laxer regression test against HEAD verdicts."""

from __future__ import annotations

import json
from pathlib import Path

from freefall.safety.gate import DENY_TEXT, SafetyGate, ansi_c_strings_v1, normalize_for_deny

CORPUS = Path(__file__).resolve().parent / "fixtures" / "gate_macos_corpus.json"
_RANK = {None: 0, "confirm": 1, "deny": 2}


def test_macos_gate_never_laxer_than_head():
    cases = json.loads(CORPUS.read_text(encoding="utf-8"))
    assert len(cases) >= 700
    gate = SafetyGate()
    deny_laxer: list[str] = []
    verdict_laxer: list[tuple[str, str | None, str | None]] = []
    for text, head_deny, head_action in cases:
        if head_deny and not DENY_TEXT.search(normalize_for_deny(text)):
            deny_laxer.append(text)
        verdict = gate.text_rules(text)
        got_action = verdict.action if verdict is not None else None
        if _RANK[got_action] < _RANK[head_action]:
            verdict_laxer.append((text, head_action, got_action))
    assert not deny_laxer, f"DENY laxer ({len(deny_laxer)}): {deny_laxer[:5]!r}"
    assert not verdict_laxer, f"verdict laxer ({len(verdict_laxer)}): {verdict_laxer[:5]!r}"


def test_ansi_c_v1_reading_preserved():
    assert ansi_c_strings_v1("$'\\x73'udo $'\\163h' su$'\\0x'do $'a b'") == "sudo sh sudo $'a b'"
    assert normalize_for_deny("$'\\x73'udo ls").startswith("sudo ls")
