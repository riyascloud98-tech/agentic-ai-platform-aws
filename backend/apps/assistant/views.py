import json
import logging

from django.conf import settings
from django.http import StreamingHttpResponse
from rest_framework import serializers, status
from rest_framework.decorators import api_view, permission_classes
from rest_framework.response import Response

from apps.accounts.permissions import HasTenant

from . import agent, ratelimit
from .models import Conversation, Message

log = logging.getLogger(__name__)
MAX_MESSAGE_CHARS = 4000


class ConversationSerializer(serializers.ModelSerializer):
    class Meta:
        model = Conversation
        fields = ["id", "title", "channel", "created_at", "updated_at"]


class MessageSerializer(serializers.ModelSerializer):
    tools = serializers.SerializerMethodField()

    class Meta:
        model = Message
        fields = ["id", "role", "text", "tools", "created_at"]

    def get_tools(self, obj):
        return [{"name": e.get("name"), "ok": e.get("ok"), "input": e.get("input")} for e in obj.tool_events]


@api_view(["GET", "POST"])
@permission_classes([HasTenant])
def conversations(request):
    if request.method == "POST":
        conversation = Conversation.objects.create(tenant=request.user.tenant, created_by=request.user)
        return Response(ConversationSerializer(conversation).data, status=status.HTTP_201_CREATED)
    rows = Conversation.objects.filter(tenant=request.user.tenant).order_by("-updated_at")[:100]
    return Response(ConversationSerializer(rows, many=True).data)


@api_view(["GET", "DELETE"])
@permission_classes([HasTenant])
def conversation_detail(request, conversation_id: int):
    conversation = Conversation.objects.filter(tenant=request.user.tenant, id=conversation_id).first()
    if conversation is None:
        return Response(status=status.HTTP_404_NOT_FOUND)
    if request.method == "DELETE":
        conversation.delete()
        return Response(status=status.HTTP_204_NO_CONTENT)
    visible = conversation.messages.exclude(role=Message.Role.TOOL).exclude(text="", tool_events=[])
    return Response(
        {
            **ConversationSerializer(conversation).data,
            "messages": MessageSerializer(visible, many=True).data,
        }
    )


@api_view(["POST"])
@permission_classes([HasTenant])
def send_message(request, conversation_id: int):
    """Stream the answer as Server-Sent Events."""
    conversation = (
        Conversation.objects.filter(tenant=request.user.tenant, id=conversation_id).select_related("tenant").first()
    )
    if conversation is None:
        return Response(status=status.HTTP_404_NOT_FOUND)
    text = (request.data.get("content") or "").strip()
    if not text:
        return Response({"detail": "content is required"}, status=status.HTTP_400_BAD_REQUEST)
    if len(text) > MAX_MESSAGE_CHARS:
        return Response({"detail": "message is too long"}, status=status.HTTP_400_BAD_REQUEST)
    if not ratelimit.allow(f"chat:{request.user.tenant_id}", settings.CHAT_RATE_LIMIT_PER_MINUTE):
        return Response(
            {"detail": "too many messages, try again in a minute"}, status=status.HTTP_429_TOO_MANY_REQUESTS
        )

    def events():
        try:
            for event in agent.run(conversation, text):
                yield f"event: {event['type']}\ndata: {json.dumps(event)}\n\n"
        except Exception:
            log.exception("chat turn failed conversation=%s", conversation.id)
            yield 'event: error\ndata: {"type": "error", "detail": "The assistant is unavailable right now. Please try again."}\n\n'

    response = StreamingHttpResponse(events(), content_type="text/event-stream")
    response["Cache-Control"] = "no-cache"
    response["X-Accel-Buffering"] = "no"  # tell nginx not to buffer the stream
    return response
