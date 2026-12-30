import hashlib
import secrets

from django.contrib.auth.models import AbstractUser
from django.db import models


class Tenant(models.Model):
    """One customer company. Every row below a tenant carries its id."""

    name = models.CharField(max_length=120)
    slug = models.SlugField(unique=True)
    created_at = models.DateTimeField(auto_now_add=True)

    def __str__(self) -> str:
        return self.name


class User(AbstractUser):
    class Role(models.TextChoices):
        ADMIN = "admin", "Admin"
        AGENT = "agent", "Support agent"

    tenant = models.ForeignKey(Tenant, on_delete=models.CASCADE, null=True, related_name="users")
    role = models.CharField(max_length=16, choices=Role.choices, default=Role.AGENT)

    @property
    def is_tenant_admin(self) -> bool:
        return self.role == self.Role.ADMIN


class ApiKey(models.Model):
    """Partner API key. Only a SHA-256 hash is stored; the key is shown once."""

    PREFIX = "spk_"

    tenant = models.ForeignKey(Tenant, on_delete=models.CASCADE, related_name="api_keys")
    name = models.CharField(max_length=80)
    key_prefix = models.CharField(max_length=12, db_index=True)
    key_hash = models.CharField(max_length=64, unique=True)
    created_by = models.ForeignKey(User, on_delete=models.SET_NULL, null=True)
    created_at = models.DateTimeField(auto_now_add=True)
    last_used_at = models.DateTimeField(null=True, blank=True)
    revoked_at = models.DateTimeField(null=True, blank=True)

    @staticmethod
    def hash(raw_key: str) -> str:
        return hashlib.sha256(raw_key.encode()).hexdigest()

    @classmethod
    def issue(cls, *, tenant: Tenant, name: str, created_by: User | None = None) -> tuple["ApiKey", str]:
        raw = cls.PREFIX + secrets.token_urlsafe(32)
        key = cls.objects.create(
            tenant=tenant,
            name=name,
            key_prefix=raw[:12],
            key_hash=cls.hash(raw),
            created_by=created_by,
        )
        return key, raw
