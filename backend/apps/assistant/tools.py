"""The assistant's tools. Each tool has a JSON schema for the model, a
validator (inputs are model output, so they are checked before anything runs)
and a function that calls the business services."""

import json
from dataclasses import dataclass

from apps.inbox import services
from apps.knowledge.search import search


@dataclass
class ToolContext:
    tenant_id: int
    conversation: object | None = None


class ToolInputError(ValueError):
    pass


def _text(data: dict, key: str, *, max_len: int, required: bool = True) -> str:
    value = data.get(key)
    if value is None and not required:
        return ""
    if not isinstance(value, str) or (required and not value.strip()):
        raise ToolInputError(f"'{key}' must be a non-empty string")
    return value.strip()[:max_len]


def _search_knowledge(ctx: ToolContext, data: dict) -> dict:
    return {"results": search(ctx.tenant_id, _text(data, "query", max_len=300))}


def _lookup_order(ctx: ToolContext, data: dict) -> dict:
    order = services.find_order(ctx.tenant_id, _text(data, "order_number", max_len=20))
    return {"found": order is not None, "order": services.order_summary(order) if order else None}


def _create_ticket(ctx: ToolContext, data: dict) -> dict:
    priority = data.get("priority", "normal")
    if priority not in ("low", "normal", "high"):
        raise ToolInputError("'priority' must be low, normal or high")
    ticket = services.create_ticket(
        tenant_id=ctx.tenant_id,
        subject=_text(data, "subject", max_len=200),
        summary=_text(data, "summary", max_len=4000),
        priority=priority,
        source="assistant",
        conversation=ctx.conversation,
    )
    return {"ticket_id": ticket.id, "status": ticket.status, "priority": ticket.priority}


def _request_refund(ctx: ToolContext, data: dict) -> dict:
    return services.request_refund(
        tenant_id=ctx.tenant_id,
        order_number=_text(data, "order_number", max_len=20),
        reason=_text(data, "reason", max_len=2000),
        conversation=ctx.conversation,
    )


TOOLS = {
    "search_knowledge": (
        {
            "name": "search_knowledge",
            "description": "Search the company's help-center articles (shipping, returns, warranty, account). Use it before answering any policy question.",
            "input_schema": {
                "type": "object",
                "properties": {"query": {"type": "string", "description": "What to look for, in plain words"}},
                "required": ["query"],
            },
        },
        _search_knowledge,
    ),
    "lookup_order": (
        {
            "name": "lookup_order",
            "description": "Get the status, item and tracking details of one order by its number (format SP-1234).",
            "input_schema": {
                "type": "object",
                "properties": {"order_number": {"type": "string"}},
                "required": ["order_number"],
            },
        },
        _lookup_order,
    ),
    "create_ticket": (
        {
            "name": "create_ticket",
            "description": "Open a ticket for the human support team when the customer asks for a person, or the issue can't be solved with the other tools.",
            "input_schema": {
                "type": "object",
                "properties": {
                    "subject": {"type": "string"},
                    "summary": {"type": "string", "description": "What the customer needs, with any order numbers"},
                    "priority": {"type": "string", "enum": ["low", "normal", "high"]},
                },
                "required": ["subject", "summary", "priority"],
            },
        },
        _create_ticket,
    ),
    "request_refund": (
        {
            "name": "request_refund",
            "description": "Ask a support lead to approve a refund for an order. Nothing is refunded until a person approves it; tell the customer it is pending.",
            "input_schema": {
                "type": "object",
                "properties": {
                    "order_number": {"type": "string"},
                    "reason": {"type": "string", "description": "Why the customer wants a refund"},
                },
                "required": ["order_number", "reason"],
            },
        },
        _request_refund,
    ),
}

TOOL_SCHEMAS = [schema for schema, _ in TOOLS.values()]


def run_tool(ctx: ToolContext, block: dict) -> tuple[dict, dict]:
    """Run one tool_use block. Returns (tool_result block, event for the UI)."""
    name = block.get("name")
    data = block.get("input")
    entry = TOOLS.get(name)
    try:
        if entry is None:
            raise ToolInputError(f"unknown tool {name!r}")
        if not isinstance(data, dict):
            raise ToolInputError("input must be an object")
        output = entry[1](ctx, data)
        is_error = False
    except ToolInputError as exc:
        output = {"error": str(exc), "input_received": data}
        is_error = True
    result = {
        "type": "tool_result",
        "tool_use_id": block["id"],
        "content": json.dumps(output, default=str),
    }
    if is_error:
        result["is_error"] = True
    event = {"name": name, "input": data, "ok": not is_error, "output": output}
    return result, event
