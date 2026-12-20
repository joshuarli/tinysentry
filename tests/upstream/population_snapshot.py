"""Collect only normalized, synthetic API results for the population comparison."""

import json
from collections.abc import Iterator
from dataclasses import dataclass, field
from pathlib import Path
from typing import TypedDict

import pytest


class ObservedEvent(TypedDict):
    case: str
    group: str
    message: str


@dataclass
class Snapshot:
    facts: dict[str, str] = field(default_factory=dict)
    events: list[ObservedEvent] = field(default_factory=list)


@pytest.fixture(scope="session")
def snapshot() -> Iterator[Snapshot]:
    result = Snapshot()
    yield result
    if result.events:
        Path("population.json").write_text(
            json.dumps({"schema": 2, "events": result.events, "facts": result.facts}) + "\n"
        )
