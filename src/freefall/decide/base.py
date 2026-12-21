"""Decider contract and shared answer validation.

Backends: OpenAI Decisions API (`openai:<model>`) and the offline `local`
heuristic decider (`decide/local.py`).
"""

from __future__ import annotations

from dataclasses import dataclass
from time import perf_counter
from typing import Literal, Protocol, Sequence, runtime_checkable

from ..types import Frame

__all__ = [
    "Question",
    "Answer",
    "Decider",
    "Frame",
    "addressed_to_agent",
    "target",
    "step_done",
    "risk",
    "needs_replan",
    "MalformedDecision",
    "validate",
    "levels",
    "number",
    "answers",
]


class MalformedDecision(ValueError):
    """The backend answered, but with nothing usable; fails closed in the gate."""


@dataclass
class Question:
    name: str
    kind: Literal["predicate", "choice", "score"]
    instructions: str
    options: list[str] | None = None  # for choice
    levels: int | None = None  # for score (2-10)


@dataclass
class Answer:
    name: str
    kind: str
    probability: float | None = None
    choice: str | None = None
    probabilities: dict[str, float] | None = None
    score: float | None = None
    latency_ms: float = 0.0
    backend: str = ""
    confidence: float | None = None


@runtime_checkable
class Decider(Protocol):
    name: str

    async def decide(
        self,
        questions: list[Question],
        *,
        text: str = "",
        images: Sequence[Frame] = (),
        state: dict | None = None,
    ) -> list[Answer]: ...


def validate(questions):
    if len({q.name for q in questions}) != len(questions):
        raise ValueError("Duplicate question name")
    for q in questions:
        if not q.name or q.kind not in ("predicate", "choice", "score"):
            raise ValueError("Invalid question")
        if q.kind == "choice" and (not q.options or len(set(q.options)) != len(q.options) or len(q.options) < 2):
            raise ValueError("Provide at least two distinct options")
        if q.kind == "score" and q.levels is not None and (type(q.levels) is not int or not 2 <= q.levels <= 10):
            raise ValueError("Provide 2 to 10 score levels")


def levels(q):
    return [f"Level {i} on a scale from 0 to {(q.levels or 5) - 1}" for i in range(q.levels or 5)]


def number(value, maximum=1):
    if type(value) not in (float, int) or not 0 <= value <= maximum:
        raise ValueError("Invalid decision value")
    return float(value)


def _field(row, key):
    if not isinstance(row, dict):
        raise ValueError("Invalid decision answer")
    try:
        return row[key]
    except KeyError:
        raise ValueError(f"Missing {key} in decision answer") from None


def answers(questions, rows, backend, start):
    if not isinstance(rows, (list, tuple)):
        raise ValueError("Decision answers must be a list")
    if any(not isinstance(row, dict) or not isinstance(row.get("name"), str) for row in rows):
        raise ValueError("Invalid decision answer")
    by_name = {row["name"]: row for row in rows}
    if len(rows) != len(questions) or set(by_name) != {q.name for q in questions}:
        raise ValueError("Incomplete or duplicate decision answers")
    elapsed = (perf_counter() - start) * 1000
    result = []
    for q in questions:
        row = by_name[q.name]
        if row.get("type", q.kind) != q.kind:
            raise ValueError(f"Refusal or wrong type for {q.name}")
        answer = Answer(q.name, q.kind, backend=backend, latency_ms=elapsed)
        if q.kind == "predicate":
            answer.probability = number(_field(row, "probability"))
        elif q.kind == "choice":
            choice = _field(row, "choice")
            if choice not in q.options:
                raise ValueError("Unknown choice")
            answer.choice = choice
        else:
            answer.score = number(_field(row, "score"), (q.levels or 5) - 1)
        probs = row.get("probabilities")
        if probs is not None:
            if isinstance(probs, list):
                try:
                    probs = {str(p["value"]): p["probability"] for p in probs}
                except (KeyError, TypeError):
                    raise ValueError("Invalid probabilities") from None
            if not isinstance(probs, dict):
                raise ValueError("Invalid probabilities")
            if q.kind == "choice" and set(probs) != set(q.options):
                raise ValueError("Invalid choice probabilities")
            answer.probabilities = {str(k): number(v) for k, v in probs.items()}
        if row.get("confidence") is not None:
            answer.confidence = number(row["confidence"])
        result.append(answer)
    return result


def addressed_to_agent() -> Question:
    return Question(
        name="addressed_to_agent",
        kind="predicate",
        instructions=(
            "Is this transcript chunk a request or instruction addressed to the computer "
            "assistant (as opposed to background talk, a phone call, or the user talking "
            "to someone else)?"
        ),
    )


def target(options: list[str]) -> Question:
    return Question(
        name="target",
        kind="choice",
        instructions=(
            "The user referred to something on screen (for example 'this' or 'that'). "
            "Which candidate element do they most likely mean?"
        ),
        options=options,
    )


def step_done() -> Question:
    return Question(
        name="step_done",
        kind="predicate",
        instructions=("Looking at the latest screenshot, has the expected effect described in the text happened?"),
    )


def risk(levels: int = 5) -> Question:
    return Question(
        name="risk",
        kind="score",
        instructions=(
            "Is executing this computer action right now irreversible and high-risk? High "
            "only for: sending a message, email or post (pressing Send, or Return in a "
            "message box), deleting files or data, purchases and payments, entering a "
            "password or other credentials. Everything else is low, even when it changes "
            "something: opening, navigating, scrolling, typing into ordinary fields, "
            "editing a draft, saving, closing or quitting an app, dragging, copying, pasting."
        ),
        levels=levels,
    )


def needs_replan() -> Question:
    return Question(
        name="needs_replan",
        kind="predicate",
        instructions=(
            "Given the latest screenshot and the plan in the text, is the plan stale "
            "(the screen changed in a way that makes the remaining steps wrong, e.g. a "
            "dialog, error, login wall or a different app appeared)?"
        ),
    )
