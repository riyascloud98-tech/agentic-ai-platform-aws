import json

import pytest
from django.utils import timezone
from rest_framework.test import APIClient
from rest_framework_simplejwt.tokens import RefreshToken

from apps.accounts.models import Tenant, User
from apps.assistant.llm import fake
from apps.inbox.models import Order


@pytest.fixture(autouse=True)
def _offline_llm(settings, monkeypatch, tmp_path):
    settings.LLM_PROVIDER = "fake"
    settings.S3_BUCKET = None
    settings.MEDIA_ROOT = tmp_path
    settings.CACHES = {"default": {"BACKEND": "django.core.cache.backends.locmem.LocMemCache"}}
    monkeypatch.setattr(fake.FakeProvider, "__init__", lambda self, delay=0: setattr(self, "delay", 0))


@pytest.fixture
def tenant(db):
    return Tenant.objects.create(name="Test Outdoor", slug="test-outdoor")


@pytest.fixture
def other_tenant(db):
    return Tenant.objects.create(name="Other Co", slug="other-co")


def _user(tenant, username, role):
    user = User.objects.create(username=username, tenant=tenant, role=role)
    user.set_password("a-long-test-password")
    user.save()
    return user


@pytest.fixture
def lead(tenant):
    return _user(tenant, "lead", User.Role.ADMIN)


@pytest.fixture
def agent_user(tenant):
    return _user(tenant, "agent", User.Role.AGENT)


def client_for(user) -> APIClient:
    client = APIClient()
    client.credentials(HTTP_AUTHORIZATION=f"Bearer {RefreshToken.for_user(user).access_token}")
    return client


@pytest.fixture
def lead_client(lead):
    return client_for(lead)


@pytest.fixture
def agent_client(agent_user):
    return client_for(agent_user)


@pytest.fixture
def orders(tenant):
    now = timezone.now()
    Order.objects.create(
        tenant=tenant,
        number="SP-1001",
        customer_email="a@example.com",
        item="Tent",
        total_cents=18900,
        status="delivered",
        placed_at=now,
    )
    Order.objects.create(
        tenant=tenant,
        number="SP-1002",
        customer_email="a@example.com",
        item="Backpack",
        total_cents=12900,
        status="shipped",
        carrier="UPS",
        tracking_code="1Z123",
        placed_at=now,
    )


def read_sse(response) -> list[dict]:
    body = b"".join(response.streaming_content).decode()
    events = []
    for frame in body.strip().split("\n\n"):
        data = [line[6:] for line in frame.splitlines() if line.startswith("data: ")]
        if data:
            events.append(json.loads(data[0]))
    return events


def chat(client, text: str) -> tuple[int, list[dict]]:
    conversation = client.post("/api/chat/conversations").json()
    response = client.post(f"/api/chat/conversations/{conversation['id']}/messages", {"content": text}, format="json")
    return conversation["id"], read_sse(response)
