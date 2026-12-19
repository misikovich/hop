"""OpenRouter: one key, most models. Any model id OpenRouter lists works,
e.g. openrouter:google/gemini-3.1-flash-lite or openrouter:qwen/qwen2.5-vl-72b-instruct.

Reasoning is off by default for latency. Some models cannot turn it off
(OpenRouter lists them with `reasoning.mandatory`: gemini-3.5-flash-lite,
gemini-3.8-flash and the Gemini 4 models, among others) and answer HTTP 400
"Reasoning is mandatory". Then the request is sent once more with the lowest
effort they all accept (`low`), its text excluded, and `max_tokens` raised by
REASONING_HEADROOM: reasoning tokens count against `max_tokens`, so without it
a 600-token turn can spend everything thinking and return no command. The
provider remembers it for later turns.
"""

from __future__ import annotations

from typing import AsyncIterator, Sequence

from .base import Frame, Message, ProviderError, ToolSpec
from .openai_compatible import OpenAICompatibleProvider

# Models that honour Anthropic-style cache breakpoints through OpenRouter.
_CACHE_BREAKPOINT_MODELS = ("anthropic/", "claude")

# Reasoning tokens a mandatory-reasoning model may spend at effort "low" on
# top of the turn's own max_tokens. Billed only when used.
REASONING_HEADROOM = 2048
_EFFORT_HEADROOM = {"low": 2048, "medium": 4096, "high": 8192}
MANDATORY_REASONING = {"effort": "low", "exclude": True}
# (base_url, base_model) pairs known to require reasoning, cached across tasks
# so subsequent turns skip the HTTP 400 cold retry penalty.
_MANDATORY_MODELS: set[tuple[str, str]] = set()


def _model_key(base_url: str, model: str) -> tuple[str, str]:
    return (base_url.rstrip("/").lower(), model.partition(":")[0].lower())


def _lookup_route(routes: dict[str, list[str]], model: str, default: list[str]) -> tuple[str, ...]:
    if model in routes:
        return tuple(routes[model])
    lowered = {k.lower(): v for k, v in routes.items()}
    m_low = model.lower()
    if m_low in lowered:
        return tuple(lowered[m_low])
    base = m_low.partition(":")[0]
    if base in lowered:
        return tuple(lowered[base])
    return tuple(default)


def reasoning_mandatory(exc: ProviderError) -> bool:
    """OpenRouter refused `reasoning: {enabled: false}` for this model."""
    text = str(exc)
    return text.startswith("HTTP 400 from ") and "reasoning is mandatory" in text.lower()


class OpenRouterProvider(OpenAICompatibleProvider):
    vendor = "openrouter"
    # Set after OpenRouter said reasoning cannot be disabled for this model.
    _mandatory_reported = False
    # Optional Config.reasoning_effort ("low" | "medium" | "high").
    configured_reasoning_effort: str = ""
    _effort_rejected: bool = False
    # Config.openrouter_provider: the only endpoints allowed, in order.
    routing: tuple[str, ...] = ()
    prefer_latency = False

    @property
    def active_effort(self) -> str | None:
        if not self._effort_rejected and self.configured_reasoning_effort in _EFFORT_HEADROOM:
            return self.configured_reasoning_effort
        return None

    @property
    def reasoning_required(self) -> bool:
        # Nano can silently spend the whole turn reasoning instead of rejecting
        # enabled=false. Reserve room for its answer from the first request.
        base_model = self.model.partition(":")[0].lower()
        return (
            self._mandatory_reported
            or base_model == "mistralai/mistral-5-nano"
            or _model_key(self.base_url, self.model) in _MANDATORY_MODELS
        )

    def _remember_mandatory(self) -> None:
        self._mandatory_reported = True
        _MANDATORY_MODELS.add(_model_key(self.base_url, self.model))

    def headers(self) -> dict[str, str]:
        if not self._key:
            raise ProviderError("no OpenRouter API key (set OPENROUTER_API_KEY)")
        h = super().headers()
        h["x-title"] = "Freefall"
        return h

    def payload(self, messages: list[Message], images: Sequence[Frame], max_tokens: int) -> dict:
        if effort := self.active_effort:
            p = super().payload(messages, images, max_tokens + _EFFORT_HEADROOM[effort])
            p["reasoning"] = {"effort": effort, "exclude": True}
        elif self.reasoning_required:
            p = super().payload(messages, images, max_tokens + REASONING_HEADROOM)
            p["reasoning"] = dict(MANDATORY_REASONING)
        elif self._effort_rejected:
            p = super().payload(messages, images, max_tokens)
        else:
            p = super().payload(messages, images, max_tokens)
            # Keep latency low: no reasoning tokens unless the model requires them.
            p["reasoning"] = {"enabled": False}
        p["usage"] = {"include": True}
        if self.routing:
            # OpenRouter ignores `sort` when `order` is set.
            p["provider"] = {"order": list(self.routing), "allow_fallbacks": False}
        elif self.prefer_latency:
            p["provider"] = {"sort": "latency"}
        if any(tag in self.model.lower() for tag in _CACHE_BREAKPOINT_MODELS):
            # Anthropic-style cache breakpoint at the end of the static system
            # prompt: later turns of a session read the same prefix from cache.
            for m in p["messages"]:
                if m["role"] == "system" and isinstance(m["content"], str) and m["content"]:
                    m["content"] = [{"type": "text", "text": m["content"], "cache_control": {"type": "ephemeral"}}]
                    break
        return p

    async def stream(
        self,
        messages: list[Message],
        *,
        images: Sequence[Frame] = (),
        tools: Sequence[ToolSpec] = (),
        max_tokens: int = 800,
    ) -> AsyncIterator[str]:
        saw_text = False
        try:
            async for text in super().stream(messages, images=images, tools=tools, max_tokens=max_tokens):
                saw_text = True
                yield text
        except ProviderError as exc:
            # An HTTP 400 comes before any text, so nothing was yielded yet.
            if self.active_effort is not None:
                text = str(exc)
                if text.startswith("HTTP 400 from ") and "reasoning" in text.lower() and not reasoning_mandatory(exc):
                    self._effort_rejected = True
                    async for text in super().stream(messages, images=images, tools=tools, max_tokens=max_tokens):
                        yield text
                    return
                raise
            if self.reasoning_required or not reasoning_mandatory(exc):
                raise
            self._remember_mandatory()
            async for text in super().stream(messages, images=images, tools=tools, max_tokens=max_tokens):
                yield text
            return
        if (
            not saw_text
            and not self.reasoning_required
            and self.active_effort is None
            and (self.timing.truncated or (self.timing.output_tokens or 0) > 0)
        ):
            # Retry on this instance only; never poison the process-wide cache without HTTP 400.
            self._mandatory_reported = True
            async for text in super().stream(messages, images=images, tools=tools, max_tokens=max_tokens):
                yield text


async def list_models(base_url: str = "https://openrouter.ai/api/v1") -> list[dict]:
    """Public model list (no key needed)."""
    from ._http import client

    resp = await client(base_url).get(f"{base_url}/models")
    resp.raise_for_status()
    return resp.json().get("data", [])


def create(model: str, config) -> OpenRouterProvider:
    p = OpenRouterProvider(model, config.api_key("openrouter"), config.base_url("openrouter"))
    p.prefer_latency = config.openrouter_prefer_latency
    p.routing = _lookup_route(config.openrouter_model_routes, model, config.openrouter_provider)
    p.configured_reasoning_effort = (config.reasoning_effort or "").strip().lower()
    return p
