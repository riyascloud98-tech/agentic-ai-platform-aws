from collections.abc import Iterator
from dataclasses import dataclass, field
from typing import Any, Protocol


@dataclass
class TurnResult:
    content: list[dict]  # content blocks, JSON-ready, to store and replay
    stop_reason: str
    model: str
    usage: dict = field(default_factory=dict)


# A provider streams one model turn. It yields:
#   ("text", str)          a piece of the visible answer
#   ("reset", None)        drop the text of this turn so far (it is being retried)
#   ("final", TurnResult)  always last
Event = tuple[str, Any]


class Provider(Protocol):
    name: str

    def stream_turn(self, *, system: str, messages: list[dict], tools: list[dict]) -> Iterator[Event]: ...
