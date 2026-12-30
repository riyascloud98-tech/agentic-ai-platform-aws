from django.utils import timezone
from rest_framework import authentication, exceptions

from apps.accounts.models import ApiKey


class PartnerPrincipal:
    """The caller of the partner API: a tenant, identified by its API key."""

    is_authenticated = True

    def __init__(self, api_key: ApiKey):
        self.api_key = api_key
        self.tenant = api_key.tenant
        self.tenant_id = api_key.tenant_id


class ApiKeyAuthentication(authentication.BaseAuthentication):
    """`Authorization: Bearer spk_...`.

    In AWS, API Gateway first checks its own usage-plan key (x-api-key) and
    throttles; this key then says which tenant is calling."""

    def authenticate(self, request):
        header = request.headers.get("Authorization", "")
        if not header.startswith("Bearer "):
            return None
        raw = header.removeprefix("Bearer ").strip()
        if not raw.startswith(ApiKey.PREFIX):
            raise exceptions.AuthenticationFailed("invalid API key")
        key = ApiKey.objects.select_related("tenant").filter(key_hash=ApiKey.hash(raw), revoked_at__isnull=True).first()
        if key is None:
            raise exceptions.AuthenticationFailed("invalid API key")
        ApiKey.objects.filter(id=key.id).update(last_used_at=timezone.now())
        return PartnerPrincipal(key), key

    def authenticate_header(self, request):
        return "Bearer"
