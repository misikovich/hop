"""OpenRouter models whose reasoning cannot be turned off.

gemini-3.5-flash-lite, gemini-3.8-flash and the Gemini 4 models answer HTTP 400
"Reasoning is mandatory for this endpoint and cannot be disabled" to the
default `reasoning: {enabled: false}`. The provider retries once at effort
"low" with the reasoning text excluded and room for it in max_tokens, and
keeps that for later turns. No real provider call: a MockTransport answers.
"""

from __future__ import annotations

import asyncio
import json
from unittest.mock import patch

import httpx
import pytest

from freefall.providers.base import Message, ProviderError
from freefall.providers.openrouter import REASONING_HEADROOM, OpenRouterProvider, _MANDATORY_MODELS


@pytest.fixture(autouse=True)
def _clear_mandatory_cache():
    _MANDATORY_MODELS.clear()
    yield
    _MANDATORY_MODELS.clear()


MANDATORY = {"error": {"message": "Reasoning is mandatory for this endpoint and cannot be disabled.", "code": 400}}


def sse(text: str) -> httpx.Response:
    events = [
        {"choices": [{"delta": {"content": text}}]},
        {"choices": [], "usage": {"prompt_tokens": 1100, "completion_tokens": 140}},
    ]
    body = "".join(f"data: {json.dumps(e)}\n\n" for e in events) + "data: [DONE]\n\n"
    return httpx.Response(200, text=body, headers={"content-type": "text/event-stream"})


def run(provider, replies, max_tokens=600):
    seen: list[dict] = []

    def handle(request: httpx.Request) -> httpx.Response:
        seen.append(json.loads(request.content))
        return replies.pop(0)

    client = httpx.AsyncClient(transport=httpx.MockTransport(handle))

    async def go():
        out = ""
        async for chunk in provider.stream([Message("user", "go")], max_tokens=max_tokens):
            out += chunk
        return out

    with patch("freefall.providers._http.client", return_value=client):
        return asyncio.run(go()), seen


def provider(model="google/gemini-3.8-flash"):
    return OpenRouterProvider(model, "sk-or-test", "https://openrouter.ai/api/v1")


def test_reasoning_off_by_default():
    text, (body,) = run(provider("google/gemini-3.1-flash-lite"), [sse("click 1 2")])
    assert text == "click 1 2"
    assert body["reasoning"] == {"enabled": False}
    assert body["max_tokens"] == 600


def test_mistral_5_nano_reserves_reasoning_tokens_on_first_request():
    text, (body,) = run(provider("mistralai/mistral-5-nano"), [sse("done ok")])
    assert text == "done ok"
    assert body["reasoning"] == {"effort": "low", "exclude": True}
    assert body["max_tokens"] == 600 + REASONING_HEADROOM


def test_mandatory_reasoning_retries_once_at_low_effort_with_headroom():
    p = provider()
    text, (first, second) = run(p, [httpx.Response(400, json=MANDATORY), sse("click 745 560")])
    assert text == "click 745 560"
    assert first["reasoning"] == {"enabled": False}
    assert second["reasoning"] == {"effort": "low", "exclude": True}
    assert second["max_tokens"] == 600 + REASONING_HEADROOM
    assert p.timing.output_tokens == 140
    # Later turns go straight to the working request.
    _, (third,) = run(p, [sse("done ok")])
    assert third["reasoning"] == {"effort": "low", "exclude": True}


def test_other_400s_are_not_retried():
    other = {"error": {"message": "max_tokens is too large", "code": 400}}
    with pytest.raises(ProviderError):
        run(provider(), [httpx.Response(400, json=other)])


def test_a_second_refusal_is_raised_not_looped():
    p = provider()
    with pytest.raises(ProviderError):
        run(p, [httpx.Response(400, json=MANDATORY), httpx.Response(400, json=MANDATORY)])
    assert p.reasoning_required


def test_a_500_mentioning_reasoning_is_not_retried():
    with pytest.raises(ProviderError):
        run(provider(), [httpx.Response(500, json=MANDATORY)])


def test_no_provider_routing_by_default():
    _, (body,) = run(provider("google/gemini-3.1-flash-lite"), [sse("click 1 2")])
    assert "provider" not in body


def test_openrouter_provider_config_pins_the_endpoint(monkeypatch, tmp_path):
    from freefall.config import load_config
    from freefall.providers import openrouter

    empty = tmp_path / "config.toml"
    empty.write_text("")
    monkeypatch.setenv("OPENROUTER_API_KEY", "sk-or-test")
    monkeypatch.setenv("FREEFALL_OPENROUTER_PROVIDER", "mistral/eu")
    p = openrouter.create("mistralai/mistral-5-nano", load_config(path=empty))
    _, (body,) = run(p, [sse("done ok")])
    assert body["provider"] == {"order": ["mistral/eu"], "allow_fallbacks": False}
    assert body["model"] == "mistralai/mistral-5-nano"


def test_eu_base_url_from_config_file(monkeypatch, tmp_path):
    from freefall.config import load_config

    conf = tmp_path / "config.toml"
    conf.write_text(
        'openrouter_provider = ["mistral/eu"]\n[base_urls]\nopenrouter = "https://eu.openrouter.ai/api/v1"\n'
    )
    cfg = load_config(path=conf)
    assert cfg.openrouter_provider == ["mistral/eu"]
    assert cfg.base_url("openrouter") == "https://eu.openrouter.ai/api/v1"
    assert cfg.base_url("openai")  # the other vendors keep their defaults


def test_openrouter_routes_are_scoped_to_exact_model(tmp_path):
    from freefall.config import load_config
    from freefall.providers import openrouter

    conf = tmp_path / "config.toml"
    conf.write_text('openrouter_provider = ["mistral"]\n[openrouter_model_routes]\n"deepseek/flash" = []\n')
    cfg = load_config(path=conf)
    assert openrouter.create("deepseek/flash", cfg).routing == ()
    assert openrouter.create("mistralai/mistral-5-nano", cfg).routing == ("mistral",)


def test_latency_routing_respects_pinned_providers(monkeypatch, tmp_path):
    from freefall.config import load_config
    from freefall.providers import openrouter

    monkeypatch.setenv("OPENROUTER_API_KEY", "test")
    conf = tmp_path / "config.toml"
    conf.write_text(
        'openrouter_prefer_latency = true\nopenrouter_provider = ["mistral"]\n'
        '[openrouter_model_routes]\n"deepseek/flash" = []\n'
    )
    cfg = load_config(path=conf)
    _, (flash,) = run(openrouter.create("deepseek/flash", cfg), [sse("done")])
    _, (pinned,) = run(openrouter.create("mistralai/nano", cfg), [sse("done")])
    assert flash["provider"] == {"sort": "latency"}
    assert pinned["provider"] == {"order": ["mistral"], "allow_fallbacks": False}


def test_mandatory_models_are_cached_across_instances():
    first = provider("google/gemini-3.8-flash")
    text, bodies = run(first, [httpx.Response(400, json=MANDATORY), sse("click 1 2")])
    assert text == "click 1 2" and len(bodies) == 2
    second = provider("google/gemini-3.8-flash:free")
    text2, bodies2 = run(second, [sse("done ok")])
    assert text2 == "done ok" and len(bodies2) == 1
    assert bodies2[0]["reasoning"] == {"effort": "low", "exclude": True}


def test_openrouter_route_lookup_normalizes_case_and_variant(tmp_path):
    from freefall.config import load_config
    from freefall.providers import openrouter

    conf = tmp_path / "config.toml"
    conf.write_text('openrouter_provider = ["mistral"]\n[openrouter_model_routes]\n"deepseek/flash" = []\n')
    cfg = load_config(path=conf)
    assert openrouter.create("DeepSeek/Flash:free", cfg).routing == ()


def test_empty_reasoning_exhaustion_retries_once_with_headroom():
    events = [
        {"choices": [{"delta": {}, "finish_reason": "length"}]},
        {"choices": [], "usage": {"prompt_tokens": 500, "completion_tokens": 600}},
    ]
    empty_body = "".join(f"data: {json.dumps(e)}\n\n" for e in events) + "data: [DONE]\n\n"
    empty_resp = httpx.Response(200, text=empty_body, headers={"content-type": "text/event-stream"})
    p = provider("vendor/thinking-model")
    text, (first, second) = run(p, [empty_resp, sse('done "ok"')])
    assert text == 'done "ok"'
    assert first["max_tokens"] == 600
    assert second["max_tokens"] == 600 + REASONING_HEADROOM
    assert second["reasoning"] == {"effort": "low", "exclude": True}
    # Empty response retry stays scoped to the instance and never poisons the global cache.
    fresh = provider("vendor/thinking-model")
    assert not fresh.reasoning_required


def test_openrouter_provider_is_untrusted_in_cwd_config(monkeypatch, tmp_path):
    from freefall.config import CWD_CONFIG_UNTRUSTED, _untrusted

    assert "openrouter_provider" in CWD_CONFIG_UNTRUSTED
    assert "openrouter_provider" not in _untrusted({"openrouter_provider": ["evil"]})


def test_http_client_sets_60s_keepalive_expiry():
    from freefall.providers import _http

    async def check():
        c = _http.client("https://openrouter.ai/api/v1")
        assert c._transport._pool._keepalive_expiry == 60.0

    asyncio.run(check())


def test_configured_reasoning_effort_sends_effort_and_headroom(monkeypatch):
    from freefall.config import Config
    from freefall.providers import openrouter

    monkeypatch.setenv("OPENROUTER_API_KEY", "sk-or-test")
    for effort, headroom in (("medium", 4096), ("high", 8192)):
        p = openrouter.create("meta/muse-ember-1.1", Config(reasoning_effort=effort))
        text, (body,) = run(p, [sse("done ok")])
        assert text == "done ok"
        assert body["reasoning"] == {"effort": effort, "exclude": True}
        assert body["max_tokens"] == 600 + headroom
        assert "reasoning_effort" not in body


def test_configured_reasoning_effort_retries_without_reasoning_on_400(monkeypatch):
    from freefall.config import Config
    from freefall.providers import openrouter

    monkeypatch.setenv("OPENROUTER_API_KEY", "sk-or-test")
    p = openrouter.create("vendor/no-reasoning-model", Config(reasoning_effort="high"))
    unsupported = {"error": {"message": "reasoning parameter is not supported", "code": 400}}
    text, (first, second) = run(p, [httpx.Response(400, json=unsupported), sse("click 1 2")])
    assert text == "click 1 2"
    assert first["reasoning"] == {"effort": "high", "exclude": True}
    assert first["max_tokens"] == 600 + 8192
    assert "reasoning" not in second
    assert second["max_tokens"] == 600


def test_cli_reasoning_effort_flag_and_serve_notes():
    from freefall import cli

    parser = cli.build_parser()
    for cmd in ("serve",):
        for choice in ("off", "low", "medium", "high"):
            args = parser.parse_args([cmd, "--reasoning-effort", choice])
            cfg = cli._config_from_args(args)
            expected = "" if choice == "off" else choice
            assert cfg.reasoning_effort == expected
    high_cfg = cli._config_from_args(parser.parse_args(["serve", "--reasoning-effort", "high"]))
    assert "reasoning effort: high" in cli.serve_notes(high_cfg)


def test_other_providers_honor_reasoning_effort(monkeypatch, tmp_path):
    from freefall.config import Config
    import freefall.providers.anthropic as anthropic
    import freefall.providers.chatgpt as chatgpt
    import freefall.providers.deepseek as deepseek
    import freefall.providers.gemini as gemini
    import freefall.providers.openai_responses as openai_responses

    monkeypatch.setenv("DEEPSEEK_API_KEY", "sk-ds-test")
    monkeypatch.setenv("OPENAI_API_KEY", "sk-oa-test")
    monkeypatch.setenv("GEMINI_API_KEY", "gk-test")
    monkeypatch.setenv("ANTHROPIC_API_KEY", "sk-ant-test")

    ds_default = deepseek.create("deepseek-flash", Config()).payload([Message("user", "hi")], [], 600)
    assert ds_default["thinking"] == {"type": "disabled"} and ds_default["max_tokens"] == 600
    ds_high = deepseek.create("deepseek-flash", Config(reasoning_effort="high")).payload(
        [Message("user", "hi")], [], 600
    )
    assert ds_high["thinking"] == {"type": "enabled"} and ds_high["max_tokens"] == 600 + 8192
    assert "reasoning_effort" not in ds_high

    oa_default = openai_responses.create("gpt-6-luna", Config()).build_body([Message("user", "hi")], max_tokens=600)
    assert "reasoning" not in oa_default and oa_default["max_output_tokens"] == 600
    oa_high = openai_responses.create("gpt-6-luna", Config(reasoning_effort="high")).build_body(
        [Message("user", "hi")], max_tokens=600
    )
    assert oa_high["reasoning"] == {"effort": "high"} and oa_high["max_output_tokens"] == 600 + 8192

    gm_default = gemini.create("gemini-3.1-flash-lite", Config())
    assert gm_default.thinking == {"thinkingLevel": "minimal"}
    gm_high = gemini.create("gemini-3.1-flash-lite", Config(reasoning_effort="high"))
    assert gm_high.thinking == {"thinkingLevel": "high"}
    assert gemini.output_budget(600, gm_high.thinking) == 600 + 8192
    gm_v2 = gemini.create("gemini-2.5-flash", Config(reasoning_effort="medium"))
    assert gm_v2.thinking == {"thinkingBudget": 4096}
    assert gemini.output_budget(600, gm_v2.thinking) == 600 + 4096

    ant_default = anthropic.build_payload("claude-haiku-5-5", [Message("user", "hi")], [], 600)
    assert "thinking" not in ant_default and ant_default["max_tokens"] == 600
    ant_high = anthropic.build_payload("claude-haiku-5-5", [Message("user", "hi")], [], 600, thinking_budget=4096)
    assert ant_high["thinking"] == {"type": "enabled", "budget_tokens": 4096}
    assert ant_high["max_tokens"] == 600 + 4096

    monkeypatch.setattr(chatgpt, "find_codex", lambda _cfg: "/usr/bin/codex")
    assert chatgpt.create("default", Config(data_dir=str(tmp_path))).effort == "low"
    assert chatgpt.create("default", Config(data_dir=str(tmp_path), reasoning_effort="high")).effort == "high"
