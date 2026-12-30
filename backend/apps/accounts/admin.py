from django.contrib import admin
from django.contrib.auth.admin import UserAdmin

from .models import ApiKey, Tenant, User


@admin.register(User)
class TenantUserAdmin(UserAdmin):
    fieldsets = UserAdmin.fieldsets + (("Tenant", {"fields": ("tenant", "role")}),)
    list_display = ("username", "email", "tenant", "role", "is_staff")


admin.site.register(Tenant)


@admin.register(ApiKey)
class ApiKeyAdmin(admin.ModelAdmin):
    list_display = ("name", "tenant", "key_prefix", "created_at", "revoked_at")
    readonly_fields = ("key_hash", "key_prefix")
