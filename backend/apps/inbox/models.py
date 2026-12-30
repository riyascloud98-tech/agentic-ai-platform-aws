from django.conf import settings
from django.db import models

from apps.accounts.models import Tenant


class Order(models.Model):
    """The tenant's shop orders (seeded demo data the agent can look up)."""

    class Status(models.TextChoices):
        PROCESSING = "processing"
        SHIPPED = "shipped"
        DELIVERED = "delivered"
        REFUNDED = "refunded"
        CANCELLED = "cancelled"

    tenant = models.ForeignKey(Tenant, on_delete=models.CASCADE, related_name="orders")
    number = models.CharField(max_length=20)
    customer_email = models.EmailField()
    item = models.CharField(max_length=200)
    total_cents = models.PositiveIntegerField()
    status = models.CharField(max_length=16, choices=Status.choices)
    carrier = models.CharField(max_length=40, blank=True)
    tracking_code = models.CharField(max_length=40, blank=True)
    placed_at = models.DateTimeField()

    class Meta:
        constraints = [models.UniqueConstraint(fields=["tenant", "number"], name="unique_order_number")]


class Ticket(models.Model):
    class Priority(models.TextChoices):
        LOW = "low"
        NORMAL = "normal"
        HIGH = "high"

    class Status(models.TextChoices):
        OPEN = "open"
        RESOLVED = "resolved"

    class Source(models.TextChoices):
        ASSISTANT = "assistant"
        PARTNER_API = "partner_api"
        STAFF = "staff"

    tenant = models.ForeignKey(Tenant, on_delete=models.CASCADE, related_name="tickets")
    subject = models.CharField(max_length=200)
    summary = models.TextField()
    priority = models.CharField(max_length=8, choices=Priority.choices, default=Priority.NORMAL)
    status = models.CharField(max_length=10, choices=Status.choices, default=Status.OPEN)
    source = models.CharField(max_length=16, choices=Source.choices)
    conversation = models.ForeignKey(
        "assistant.Conversation", on_delete=models.SET_NULL, null=True, blank=True, related_name="tickets"
    )
    created_at = models.DateTimeField(auto_now_add=True)


class Approval(models.Model):
    """An action the assistant proposed that a person must approve first."""

    class Status(models.TextChoices):
        PENDING = "pending"
        APPROVED = "approved"
        REJECTED = "rejected"
        EXECUTED = "executed"
        FAILED = "failed"

    tenant = models.ForeignKey(Tenant, on_delete=models.CASCADE, related_name="approvals")
    action = models.CharField(max_length=40)  # e.g. "refund_order"
    params = models.JSONField(default=dict)
    reason = models.TextField()
    status = models.CharField(max_length=10, choices=Status.choices, default=Status.PENDING)
    conversation = models.ForeignKey(
        "assistant.Conversation", on_delete=models.SET_NULL, null=True, blank=True, related_name="approvals"
    )
    decided_by = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.SET_NULL, null=True, blank=True)
    decided_at = models.DateTimeField(null=True, blank=True)
    result = models.CharField(max_length=300, blank=True)
    created_at = models.DateTimeField(auto_now_add=True)
