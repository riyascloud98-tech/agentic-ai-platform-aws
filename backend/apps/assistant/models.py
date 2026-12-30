from django.conf import settings
from django.db import models

from apps.accounts.models import Tenant


class Conversation(models.Model):
    class Channel(models.TextChoices):
        WEB = "web"
        PARTNER_API = "partner_api"

    tenant = models.ForeignKey(Tenant, on_delete=models.CASCADE, related_name="conversations")
    created_by = models.ForeignKey(settings.AUTH_USER_MODEL, on_delete=models.SET_NULL, null=True, blank=True)
    channel = models.CharField(max_length=16, choices=Channel.choices, default=Channel.WEB)
    title = models.CharField(max_length=120, blank=True)
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)


class Message(models.Model):
    """One entry in a conversation.

    api_content holds the exact content blocks sent to / returned by the model,
    so the history is replayed append-only and unchanged. Rows without it
    (notices, refused turns) are shown in the UI but never sent to the model.
    """

    class Role(models.TextChoices):
        USER = "user"
        ASSISTANT = "assistant"
        TOOL = "tool"  # tool results; sent to the model as a user turn
        NOTICE = "notice"  # status line from the system, e.g. "refund approved"

    conversation = models.ForeignKey(Conversation, on_delete=models.CASCADE, related_name="messages")
    role = models.CharField(max_length=10, choices=Role.choices)
    text = models.TextField(blank=True)
    api_content = models.JSONField(null=True, blank=True)
    tool_events = models.JSONField(default=list, blank=True)
    meta = models.JSONField(default=dict, blank=True)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ["id"]
