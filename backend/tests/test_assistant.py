from apps.assistant.agent import build_history
from apps.assistant.llm.claude import prepare_for_replay
from apps.assistant.models import Conversation, Message
from apps.assistant.tools import ToolContext, run_tool
from apps.inbox.models import Approval, Order, Ticket
from apps.jobs.queue import run_pending
from tests.conftest import chat


def test_order_question_uses_the_lookup_tool(agent_client, orders):
    conversation_id, events = chat(agent_client, "Where is my order SP-1002?")
    tools = [e for e in events if e["type"] == "tool"]
    assert tools == [{"type": "tool", "name": "lookup_order", "ok": True, "input": {"order_number": "SP-1002"}}]
    text = "".join(e["text"] for e in events if e["type"] == "text")
    assert "shipped" in text and "1Z123" in text
    assert events[-1]["type"] == "done"
    roles = list(Message.objects.filter(conversation_id=conversation_id).values_list("role", flat=True))
    assert roles == ["user", "assistant", "tool", "assistant"]


def test_history_is_replayed_and_alternates(agent_client, orders):
    conversation_id, _ = chat(agent_client, "Where is my order SP-1002?")
    history = build_history(Conversation.objects.get(id=conversation_id))
    assert [m["role"] for m in history] == ["user", "assistant", "user", "assistant"]
    assert history[1]["content"][-1]["type"] == "tool_use"
    assert history[2]["content"][0]["type"] == "tool_result"


def test_history_joins_turns_left_by_a_failed_request(tenant):
    conversation = Conversation.objects.create(tenant=tenant)
    for text in ("first", "second"):
        Message.objects.create(
            conversation=conversation, role="user", text=text, api_content=[{"type": "text", "text": text}]
        )
    Message.objects.create(conversation=conversation, role="notice", text="not for the model")
    history = build_history(conversation)
    assert len(history) == 1 and len(history[0]["content"]) == 2


def test_refund_needs_a_person_to_approve(agent_client, lead_client, orders):
    conversation_id, events = chat(agent_client, "I want a refund for SP-1001, it arrived torn")
    approval = Approval.objects.get()
    assert approval.status == "pending" and approval.params["order_number"] == "SP-1001"
    assert Order.objects.get(number="SP-1001").status == "delivered"  # nothing refunded yet

    assert (
        agent_client.post(
            f"/api/inbox/approvals/{approval.id}/decide", {"decision": "approve"}, format="json"
        ).status_code
        == 403
    )
    decided = lead_client.post(
        f"/api/inbox/approvals/{approval.id}/decide", {"decision": "approve"}, format="json"
    ).json()
    assert decided["status"] == "approved"

    assert run_pending() == 1  # the worker executes the approved action
    assert Order.objects.get(number="SP-1001").status == "refunded"
    approval.refresh_from_db()
    assert approval.status == "executed"
    notice = Message.objects.filter(conversation_id=conversation_id, role="notice").get()
    assert "approved" in notice.text


def test_asking_for_a_person_opens_a_ticket(agent_client, db):
    chat(agent_client, "This is urgent, I need to speak to a human")
    ticket = Ticket.objects.get()
    assert ticket.priority == "high" and ticket.source == "assistant"


def test_invalid_tool_input_is_reported_not_run(tenant):
    result, event = run_tool(
        ToolContext(tenant_id=tenant.id), {"id": "toolu_1", "name": "lookup_order", "input": {"order_number": 42}}
    )
    assert result["is_error"] is True and event["ok"] is False
    result, _ = run_tool(ToolContext(tenant_id=tenant.id), {"id": "toolu_2", "name": "drop_tables", "input": {}})
    assert result["is_error"] is True


def test_blocks_before_a_fallback_are_not_replayed():
    content = [
        {"type": "thinking", "thinking": "", "signature": "a"},
        {"type": "text", "text": "partial"},
        {"type": "fallback", "from": {"model": "m1"}, "to": {"model": "m2"}},
        {"type": "thinking", "thinking": "", "signature": "b"},
        {"type": "text", "text": "answer"},
    ]
    kept = prepare_for_replay(content)
    assert [b["type"] for b in kept] == ["text", "fallback", "thinking", "text"]
