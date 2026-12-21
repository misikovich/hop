"""Shared test setup for Hop (macOS)."""

from __future__ import annotations

import sys

import pytest

import decide_stub
import live_stub
from freefall import decide, live

# Register test-only fake decider and live stubs without shipping them in src/freefall/.
sys.modules.setdefault("freefall.decide.fake", decide_stub)
sys.modules.setdefault("freefall.live.fake", live_stub)
decide.fake = decide_stub
live.fake = live_stub
decide.DECIDERS.setdefault("fake", "fake")
live.LIVE_VENDORS.setdefault("fake", "fake")


@pytest.fixture(autouse=True)
def _no_real_speech_models(tmp_path_factory: pytest.TempPathFactory, monkeypatch: pytest.MonkeyPatch):
    """Tests never see the developer's downloaded speech models folder."""
    monkeypatch.setenv("FREEFALL_MODELS_DIR", str(tmp_path_factory.mktemp("speech-models")))


@pytest.fixture(autouse=True)
def _acting_lock_per_test(tmp_path_factory: pytest.TempPathFactory, monkeypatch: pytest.MonkeyPatch):
    """Each test gets its own acting lock instead of touching the home folder."""
    from freefall.safety import acting

    path = tmp_path_factory.mktemp("acting") / acting.FILE_NAME
    monkeypatch.setattr(acting, "lock_path", lambda: path)
