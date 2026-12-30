from rest_framework import status
from rest_framework.decorators import api_view, authentication_classes, permission_classes
from rest_framework.permissions import IsAuthenticated
from rest_framework.response import Response

from apps.assistant import agent
from apps.assistant.models import Conversation
from apps.inbox import services
from apps.inbox.models import Ticket
from apps.inbox.views import TicketSerializer

from .auth import ApiKeyAuthentication


def partner_view(methods):
    """A DRF view for the partner API: API-key auth only, no JWT, no session."""

    def wrap(func):
        func = permission_classes([IsAuthenticated])(func)
        func = authentication_classes([ApiKeyAuthentication])(func)
        return api_view(methods)(func)

    return wrap


@partner_view(["POST"])
def ask(request):
    """Ask the assistant one question; returns the final answer as JSON."""
    question = (request.data.get("question") or "").strip()
    if not question or len(question) > 4000:
        return Response({"detail": "question is required (max 4000 characters)"}, status=status.HTTP_400_BAD_REQUEST)
    conversation_id = request.data.get("conversation_id")
    conversation = None
    if conversation_id:
        conversation = (
            Conversation.objects.filter(
                tenant_id=request.user.tenant_id, id=conversation_id, channel=Conversation.Channel.PARTNER_API
            )
            .select_related("tenant")
            .first()
        )
        if conversation is None:
            return Response({"detail": "conversation not found"}, status=status.HTTP_404_NOT_FOUND)
    if conversation is None:
        conversation = Conversation.objects.create(tenant=request.user.tenant, channel=Conversation.Channel.PARTNER_API)
    result = agent.answer(conversation, question)
    return Response({"conversation_id": conversation.id, **result})


@partner_view(["GET", "POST"])
def tickets(request):
    if request.method == "GET":
        rows = Ticket.objects.filter(tenant_id=request.user.tenant_id).order_by("-created_at")[:100]
        return Response(TicketSerializer(rows, many=True).data)
    subject = (request.data.get("subject") or "").strip()
    summary = (request.data.get("summary") or "").strip()
    if not subject or not summary:
        return Response({"detail": "subject and summary are required"}, status=status.HTTP_400_BAD_REQUEST)
    ticket = services.create_ticket(
        tenant_id=request.user.tenant_id,
        subject=subject,
        summary=summary,
        priority=request.data.get("priority", "normal"),
        source=Ticket.Source.PARTNER_API,
    )
    return Response(TicketSerializer(ticket).data, status=status.HTTP_201_CREATED)


@partner_view(["GET"])
def order(request, number: str):
    found = services.find_order(request.user.tenant_id, number)
    if found is None:
        return Response(status=status.HTTP_404_NOT_FOUND)
    return Response(services.order_summary(found))
