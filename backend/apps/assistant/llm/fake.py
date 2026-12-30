"""An offline stand-in for the model: no key, no network, no cost.

It follows the same protocol as the real provider (tool_use -> tool_result ->
answer), so the whole agent loop, the tools, the approvals and the streaming UI
can be run and tested on a laptop.
"""

import json
import re
import time
import uuid
from collections.abc import Iterator

from .base import Event, TurnResult

ORDER_RE = re.compile(r"\bSP-\d{4}\b", re.IGNORECASE)
HUMAN_WORDS = ("human", "person", "someone", "ticket", "complain", "speak to", "talk to", "manager")


class FakeProvider:
    name = "fake"

    def __init__(self, delay: float = 0.01):
        self.delay = delay

    def stream_turn(self, *, system: str, messages: list[dict], tools: list[dict]) -> Iterator[Event]:
        last = messages[-1]
        results = [b for b in _blocks(last) if b.get("type") == "tool_result"]
        if results:
            text = self._answer(messages, results)
            yield from self._stream(text)
            yield (
                "final",
                TurnResult(content=[{"type": "text", "text": text}], stop_reason="end_turn", model="fake-llm"),
            )
            return

        question = " ".join(b.get("text", "") for b in _blocks(last) if b.get("type") == "text").strip()
        name, tool_input, intro = self._plan(question)
        yield from self._stream(intro)
        content = [
            {"type": "text", "text": intro},
            {"type": "tool_use", "id": f"toolu_fake_{uuid.uuid4().hex[:12]}", "name": name, "input": tool_input},
        ]
        yield ("final", TurnResult(content=content, stop_reason="tool_use", model="fake-llm"))

    def _plan(self, question: str) -> tuple[str, dict, str]:
        lowered = question.lower()
        order = ORDER_RE.search(question)
        if order and "refund" in lowered:
            return (
                "request_refund",
                {"order_number": order.group(0).upper(), "reason": question[:500]},
                "I'll ask the team to approve a refund. ",
            )
        if order:
            return "lookup_order", {"order_number": order.group(0).upper()}, "Let me look up that order. "
        if any(word in lowered for word in HUMAN_WORDS):
            priority = "high" if any(w in lowered for w in ("urgent", "asap", "angry")) else "normal"
            subject = question[:80] or "Customer request"
            return (
                "create_ticket",
                {"subject": subject, "summary": question, "priority": priority},
                "I'll pass this to our support team. ",
            )
        return "search_knowledge", {"query": question}, "Let me check the help center. "

    def _answer(self, messages: list[dict], results: list[dict]) -> str:
        calls = {b["id"]: b for b in _blocks(messages[-2]) if b.get("type") == "tool_use"}
        parts = []
        for result in results:
            call = calls.get(result.get("tool_use_id"), {})
            data = _result_data(result)
            parts.append(_describe(call.get("name"), data, result.get("is_error", False)))
        return "\n\n".join(parts)

    def _stream(self, text: str) -> Iterator[Event]:
        for word in re.findall(r"\S+\s*", text):
            if self.delay:
                time.sleep(self.delay)
            yield ("text", word)


def _blocks(message: dict) -> list[dict]:
    content = message.get("content")
    if isinstance(content, str):
        return [{"type": "text", "text": content}]
    return content or []


def _result_data(result: dict):
    content = result.get("content")
    if isinstance(content, list):
        content = "".join(b.get("text", "") for b in content if isinstance(b, dict))
    try:
        return json.loads(content)
    except (TypeError, ValueError):
        return content


def _describe(tool: str | None, data, is_error: bool) -> str:
    if is_error:
        return f"Sorry, something went wrong: {data}"
    if tool == "search_knowledge":
        hits = data.get("results", []) if isinstance(data, dict) else []
        if not hits:
            return "I couldn't find that in the help center. If you like, I can open a ticket so a person can help."
        top = hits[0]
        section = f" ({top['section']})" if top.get("section") else ""
        return f"From **{top['document']}**{section}:\n\n{top['text'][:700]}"
    if tool == "lookup_order":
        if not data.get("found"):
            return "I couldn't find that order. Please check the order number (it looks like SP-1234)."
        o = data["order"]
        line = f"Order **{o['order_number']}** ({o['item']}) is **{o['status']}**."
        if o.get("tracking_code"):
            line += f" It's with {o['carrier']}, tracking code `{o['tracking_code']}`."
        return line
    if tool == "request_refund":
        if not data.get("ok"):
            return data.get("error", "I couldn't request that refund.")
        return (
            f"I've sent the refund request to a support lead (request #{data['approval_id']}). {data.get('note', '')}"
        )
    if tool == "create_ticket":
        return f"I've opened ticket **#{data.get('ticket_id')}** for our team. Someone will get back to you soon."
    return json.dumps(data)[:500]
