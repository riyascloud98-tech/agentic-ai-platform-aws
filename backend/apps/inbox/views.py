from rest_framework import serializers, status
from rest_framework.decorators import api_view, permission_classes
from rest_framework.response import Response

from apps.accounts.permissions import HasTenant, IsTenantAdmin

from . import services
from .models import Approval, Order, Ticket


class TicketSerializer(serializers.ModelSerializer):
    class Meta:
        model = Ticket
        fields = ["id", "subject", "summary", "priority", "status", "source", "conversation", "created_at"]


class ApprovalSerializer(serializers.ModelSerializer):
    decided_by = serializers.CharField(source="decided_by.username", default=None)

    class Meta:
        model = Approval
        fields = [
            "id",
            "action",
            "params",
            "reason",
            "status",
            "conversation",
            "decided_by",
            "decided_at",
            "result",
            "created_at",
        ]


class OrderSerializer(serializers.ModelSerializer):
    class Meta:
        model = Order
        fields = [
            "id",
            "number",
            "customer_email",
            "item",
            "total_cents",
            "status",
            "carrier",
            "tracking_code",
            "placed_at",
        ]


@api_view(["GET"])
@permission_classes([HasTenant])
def tickets(request):
    rows = Ticket.objects.filter(tenant=request.user.tenant).order_by("status", "-created_at")[:200]
    return Response(TicketSerializer(rows, many=True).data)


@api_view(["POST"])
@permission_classes([HasTenant])
def resolve_ticket(request, ticket_id: int):
    updated = Ticket.objects.filter(tenant=request.user.tenant, id=ticket_id).update(status=Ticket.Status.RESOLVED)
    return Response(status=status.HTTP_204_NO_CONTENT if updated else status.HTTP_404_NOT_FOUND)


@api_view(["GET"])
@permission_classes([HasTenant])
def approvals(request):
    rows = (
        Approval.objects.filter(tenant=request.user.tenant).select_related("decided_by").order_by("-created_at")[:200]
    )
    return Response(ApprovalSerializer(rows, many=True).data)


@api_view(["POST"])
@permission_classes([IsTenantAdmin])
def decide_approval(request, approval_id: int):
    approval = Approval.objects.filter(tenant=request.user.tenant, id=approval_id).first()
    if approval is None:
        return Response(status=status.HTTP_404_NOT_FOUND)
    decision = request.data.get("decision")
    if decision not in ("approve", "reject"):
        return Response({"detail": "decision must be approve or reject"}, status=status.HTTP_400_BAD_REQUEST)
    approval = services.decide(approval, approve=decision == "approve", user=request.user)
    return Response(ApprovalSerializer(approval).data)


@api_view(["GET"])
@permission_classes([HasTenant])
def orders(request):
    rows = Order.objects.filter(tenant=request.user.tenant).order_by("-placed_at")
    return Response(OrderSerializer(rows, many=True).data)
