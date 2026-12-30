from django.core.files.uploadedfile import SimpleUploadedFile

from apps.jobs.queue import run_pending
from apps.knowledge.ingest import split_into_chunks
from apps.knowledge.search import search

ARTICLE = b"""# Returns

## Return window
You can return unused items within 30 days of delivery.

## Refunds
Refunds are paid back within 5 business days.
"""


def test_split_into_chunks_uses_headings():
    chunks = split_into_chunks(ARTICLE.decode())
    assert [heading for heading, _ in chunks] == ["Return window", "Refunds"]


def test_upload_ingest_and_search(lead_client, tenant):
    upload = SimpleUploadedFile("returns.md", ARTICLE, content_type="text/markdown")
    doc = lead_client.post("/api/knowledge/documents/upload", {"file": upload}, format="multipart").json()
    assert doc["status"] == "processing"
    assert run_pending() == 1
    docs = lead_client.get("/api/knowledge/documents").json()
    assert docs[0]["status"] == "ready" and docs[0]["chunk_count"] == 2
    hits = search(tenant.id, "how many days to return an item")
    assert hits and hits[0]["section"] == "Return window"


def test_upload_rejects_other_file_types(lead_client):
    upload = SimpleUploadedFile("evil.exe", b"MZ", content_type="application/octet-stream")
    assert lead_client.post("/api/knowledge/documents/upload", {"file": upload}, format="multipart").status_code == 400


def test_agents_cannot_upload(agent_client):
    upload = SimpleUploadedFile("a.md", b"# A\n\ntext", content_type="text/markdown")
    assert agent_client.post("/api/knowledge/documents/upload", {"file": upload}, format="multipart").status_code == 403


def test_search_is_scoped_to_the_tenant(lead_client, other_tenant):
    upload = SimpleUploadedFile("returns.md", ARTICLE, content_type="text/markdown")
    lead_client.post("/api/knowledge/documents/upload", {"file": upload}, format="multipart")
    run_pending()
    assert search(other_tenant.id, "return window") == []
