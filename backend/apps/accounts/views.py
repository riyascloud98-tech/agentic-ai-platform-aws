from django.utils import timezone
from rest_framework import serializers, status
from rest_framework.decorators import api_view, permission_classes
from rest_framework.response import Response

from .models import ApiKey
from .permissions import HasTenant, IsTenantAdmin


@api_view(["GET"])
@permission_classes([HasTenant])
def me(request):
    user = request.user
    return Response(
        {
            "username": user.username,
            "name": user.get_full_name() or user.username,
            "role": user.role,
            "tenant": {"id": user.tenant_id, "name": user.tenant.name},
        }
    )


class ApiKeySerializer(serializers.ModelSerializer):
    class Meta:
        model = ApiKey
        fields = ["id", "name", "key_prefix", "created_at", "last_used_at", "revoked_at"]


@api_view(["GET", "POST"])
@permission_classes([IsTenantAdmin])
def api_keys(request):
    if request.method == "GET":
        keys = ApiKey.objects.filter(tenant=request.user.tenant).order_by("-created_at")
        return Response(ApiKeySerializer(keys, many=True).data)
    name = (request.data.get("name") or "").strip()[:80]
    if not name:
        return Response({"detail": "name is required"}, status=status.HTTP_400_BAD_REQUEST)
    key, raw = ApiKey.issue(tenant=request.user.tenant, name=name, created_by=request.user)
    # The raw key is returned once and never stored.
    return Response({**ApiKeySerializer(key).data, "key": raw}, status=status.HTTP_201_CREATED)


@api_view(["POST"])
@permission_classes([IsTenantAdmin])
def revoke_api_key(request, key_id: int):
    updated = ApiKey.objects.filter(tenant=request.user.tenant, id=key_id, revoked_at__isnull=True).update(
        revoked_at=timezone.now()
    )
    if not updated:
        return Response(status=status.HTTP_404_NOT_FOUND)
    return Response(status=status.HTTP_204_NO_CONTENT)
