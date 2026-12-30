import pytest

from apps.accounts.models import ApiKey
from apps.inbox.models import Ticket

pytestmark = pytest.mark.urls("supportpilot.urls_external")


@pytest.fixture
def partner_key(tenant):
    _, raw = ApiKey.issue(tenant=tenant, name="crm")
    return raw


def test_order_lookup_with_api_key(client, partner_key, orders):
    response = client.get("/v1/orders/SP-1002", HTTP_AUTHORIZATION=f"Bearer {partner_key}")
    assert response.status_code == 200
    assert response.json()["status"] == "shipped"


def test_bad_or_revoked_key_is_rejected(client, partner_key, orders):
    assert client.get("/v1/orders/SP-1002", HTTP_AUTHORIZATION="Bearer spk_wrong").status_code == 401
    ApiKey.objects.update(revoked_at="2026-01-01T00:00:00Z")
    assert client.get("/v1/orders/SP-1002", HTTP_AUTHORIZATION=f"Bearer {partner_key}").status_code == 401


def test_jwt_is_not_accepted_on_the_partner_api(client, lead, orders):
    from rest_framework_simplejwt.tokens import RefreshToken

    token = RefreshToken.for_user(lead).access_token
    assert client.get("/v1/orders/SP-1002", HTTP_AUTHORIZATION=f"Bearer {token}").status_code == 401


def test_create_ticket_and_ask(client, partner_key, orders):
    auth = {"HTTP_AUTHORIZATION": f"Bearer {partner_key}"}
    created = client.post(
        "/v1/tickets",
        {"subject": "Damaged box", "summary": "Box arrived crushed"},
        content_type="application/json",
        **auth,
    )
    assert created.status_code == 201
    assert Ticket.objects.get().source == "partner_api"
    answer = client.post(
        "/v1/ask", {"question": "What is the status of SP-1002?"}, content_type="application/json", **auth
    ).json()
    assert "shipped" in answer["answer"]
    assert answer["tools_used"] == [{"name": "lookup_order", "ok": True}]


def test_internal_routes_are_not_on_the_external_api(client, db):
    assert client.get("/api/chat/conversations").status_code == 404
