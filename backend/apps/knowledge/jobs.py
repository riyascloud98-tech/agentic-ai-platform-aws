from django.contrib.postgres.search import SearchVector
from django.db import transaction
from django.db.models import Value

from apps.jobs.queue import handler

from . import storage
from .ingest import split_into_chunks
from .models import Chunk, Document


@handler("ingest_document")
def ingest_document(payload: dict) -> None:
    document = Document.objects.get(id=payload["document_id"])
    try:
        text = storage.get(document.storage_key).decode("utf-8", errors="replace")
        pieces = split_into_chunks(text)
        with transaction.atomic():
            Chunk.objects.filter(document=document).delete()
            Chunk.objects.bulk_create(
                Chunk(tenant_id=document.tenant_id, document=document, position=i, heading=h, text=t)
                for i, (h, t) in enumerate(pieces)
            )
            # Headings weigh more than body text in the ranking.
            Chunk.objects.filter(document=document).update(
                search_vector=SearchVector("heading", weight="A", config="english")
                + SearchVector(Value(document.title), weight="A", config="english")
                + SearchVector("text", weight="B", config="english")
            )
            document.chunk_count = len(pieces)
            document.status = Document.Status.READY
            document.error = ""
            document.save(update_fields=["chunk_count", "status", "error"])
    except Exception as exc:
        document.status = Document.Status.FAILED
        document.error = str(exc)[:300]
        document.save(update_fields=["status", "error"])
        raise
