"""Business actions. The assistant's tools, the partner API and the staff UI
all go through these functions, so the rules live in one place."""

import logging

from django.db import transaction
from django.db.models import Count, Q
from django.utils import timezone

from apps.accounts.models import Tenant
from apps.jobs.queue import enqueue

from .models import Approval, Order, Ticket

log = logging.getLogger(__name__)


def order_summary(order: Order) -> dict:
    return {
        "order_number": order.number,
        "item": order.item,
        "status": order.status,
        "total": f"{order.total_cents / 100:.2f} USD",
        "placed_on": order.placed_at.date().isoformat(),
        "carrier": order.carrier or None,
        "tracking_code": order.tracking_code or None,
    }


def find_order(tenant_id: int, number: str) -> Order | None:
    return Order.objects.filter(tenant_id=tenant_id, number__iexact=(number or "").strip()).first()


def create_ticket(
    *, tenant_id: int, subject: str, summary: str, priority: str, source: str, conversation=None
) -> Ticket:
    if priority not in Ticket.Priority.values:
        priority = Ticket.Priority.NORMAL
    return Ticket.objects.create(
        tenant_id=tenant_id,
        subject=subject.strip()[:200] or "Customer request",
        summary=summary.strip()[:4000],
        priority=priority,
        source=source,
        conversation=conversation,
    )


def request_refund(*, tenant_id: int, order_number: str, reason: str, conversation=None) -> dict:
    """Propose a refund. Nothing is refunded until a person approves it."""
    order = find_order(tenant_id, order_number)
    if order is None:
        return {"ok": False, "error": f"No order {order_number!r} was found."}
    if order.status in (Order.Status.REFUNDED, Order.Status.CANCELLED):
        return {"ok": False, "error": f"Order {order.number} is already {order.status}."}
    existing = Approval.objects.filter(
        tenant_id=tenant_id, action="refund_order", params__order_number=order.number, status=Approval.Status.PENDING
    ).first()
    if existing:
        return {
            "ok": True,
            "approval_id": existing.id,
            "status": "pending",
            "note": "A refund request is already waiting for approval.",
        }
    approval = Approval.objects.create(
        tenant_id=tenant_id,
        action="refund_order",
        params={"order_number": order.number, "amount_cents": order.total_cents},
        reason=reason.strip()[:2000],
        conversation=conversation,
    )
    return {
        "ok": True,
        "approval_id": approval.id,
        "status": "pending",
        "note": "A support lead must approve this refund. The customer will be told once it is decided.",
    }


def decide(approval: Approval, *, approve: bool, user) -> Approval:
    with transaction.atomic():
        approval = Approval.objects.select_for_update().get(id=approval.id)
        if approval.status != Approval.Status.PENDING:
            return approval
        approval.status = Approval.Status.APPROVED if approve else Approval.Status.REJECTED
        approval.decided_by = user
        approval.decided_at = timezone.now()
        approval.save(update_fields=["status", "decided_by", "decided_at"])
        if approve:
            enqueue("execute_approval", {"approval_id": approval.id})
        else:
            _notify_conversation(
                approval, f"The refund request for order {approval.params.get('order_number')} was declined by staff."
            )
    return approval


def execute_approval(approval_id: int) -> None:
    with transaction.atomic():
        approval = Approval.objects.select_for_update().get(id=approval_id)
        if approval.status != Approval.Status.APPROVED:
            return
        if approval.action != "refund_order":
            raise ValueError(f"unknown action {approval.action}")
        order = Order.objects.select_for_update().get(
            tenant_id=approval.tenant_id, number=approval.params["order_number"]
        )
        # A real system would call the payment provider here.
        order.status = Order.Status.REFUNDED
        order.save(update_fields=["status"])
        approval.status = Approval.Status.EXECUTED
        approval.result = f"Refunded {order.total_cents / 100:.2f} USD"
        approval.save(update_fields=["status", "result"])
    _notify_conversation(approval, f"Good news: the refund for order {order.number} was approved and processed.")


def _notify_conversation(approval: Approval, text: str) -> None:
    if approval.conversation_id:
        from apps.assistant.models import Message

        Message.objects.create(conversation_id=approval.conversation_id, role=Message.Role.NOTICE, text=text)


def write_daily_digest() -> None:
    for tenant in Tenant.objects.all():
        stats = Ticket.objects.filter(tenant=tenant).aggregate(
            open=Count("id", filter=Q(status=Ticket.Status.OPEN)),
            high=Count("id", filter=Q(status=Ticket.Status.OPEN, priority=Ticket.Priority.HIGH)),
        )
        pending = Approval.objects.filter(tenant=tenant, status=Approval.Status.PENDING).count()
        log.info(
            "daily digest tenant=%s open_tickets=%s high=%s pending_approvals=%s",
            tenant.slug,
            stats["open"],
            stats["high"],
            pending,
        )
