import pytest

from apps.accounts.models import Tenant
from apps.assistant import ratelimit


def test_live_needs_no_database(client):
    response = client.get("/health/live")
    assert response.status_code == 200
    assert response.json()["status"] == "ok"


def test_health_answers_any_host_header(client):
    # The ALB health check sends the task IP as Host; it is not in ALLOWED_HOSTS.
    assert client.get("/health/live", HTTP_HOST="10.20.11.7:8001").status_code == 200
    assert client.get("/api/auth/me", HTTP_HOST="10.20.11.7:8001").status_code == 400


@pytest.mark.django_db
def test_ready_checks_database(client):
    response = client.get("/health/ready")
    assert response.status_code == 200
    assert response.json()["database"] == "ok"


def test_login_and_me(client, lead):
    tokens = client.post(
        "/api/auth/login", {"username": "lead", "password": "a-long-test-password"}, content_type="application/json"
    ).json()
    assert "access" in tokens and "refresh" in tokens
    me = client.get("/api/auth/me", HTTP_AUTHORIZATION=f"Bearer {tokens['access']}").json()
    assert me["role"] == "admin"
    assert me["tenant"]["name"] == "Test Outdoor"


def test_anonymous_is_rejected(client, db):
    assert client.get("/api/chat/conversations").status_code == 401


def test_tenants_cannot_see_each_other(lead_client, other_tenant):
    from tests.conftest import _user, client_for

    conversation = lead_client.post("/api/chat/conversations").json()
    outsider = client_for(_user(other_tenant, "outsider", "admin"))
    assert outsider.get(f"/api/chat/conversations/{conversation['id']}").status_code == 404
    assert outsider.get("/api/chat/conversations").json() == []


def test_api_keys_are_admin_only_and_shown_once(lead_client, agent_client):
    assert agent_client.post("/api/auth/api-keys", {"name": "x"}, format="json").status_code == 403
    created = lead_client.post("/api/auth/api-keys", {"name": "crm"}, format="json").json()
    assert created["key"].startswith("spk_")
    listed = lead_client.get("/api/auth/api-keys").json()
    assert "key" not in listed[0]
    from apps.accounts.models import ApiKey

    assert created["key"] not in ApiKey.objects.get().key_hash


def test_rate_limit_counts_per_window(db):
    assert all(ratelimit.allow("t:1", 3) for _ in range(3))
    assert ratelimit.allow("t:1", 3) is False
    assert ratelimit.allow("t:2", 3) is True


def test_tenant_str(db):
    assert str(Tenant(name="Acme")) == "Acme"
