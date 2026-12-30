from rest_framework.permissions import BasePermission


class HasTenant(BasePermission):
    """Signed in and belongs to a tenant. All tenant data is scoped by it."""

    def has_permission(self, request, view) -> bool:
        return bool(request.user and request.user.is_authenticated and request.user.tenant_id)


class IsTenantAdmin(HasTenant):
    def has_permission(self, request, view) -> bool:
        return super().has_permission(request, view) and request.user.is_tenant_admin
