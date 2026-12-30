from django.contrib.postgres.search import SearchQuery, SearchRank
from django.db.models import F

from .models import Chunk


def search(tenant_id: int, query: str, limit: int = 4) -> list[dict]:
    """Full-text search over the tenant's ready documents."""
    query = (query or "").strip()[:300]
    if not query:
        return []
    ts_query = SearchQuery(query, search_type="websearch", config="english")
    rows = (
        Chunk.objects.filter(tenant_id=tenant_id, document__status="ready", search_vector=ts_query)
        .annotate(rank=SearchRank(F("search_vector"), ts_query))
        .select_related("document")
        .order_by("-rank")[:limit]
    )
    if not rows:
        # websearch is AND-like; retry with OR across the words for recall.
        words = [w for w in query.replace("'", " ").split() if w.isalnum()][:12]
        if words:
            ts_query = SearchQuery(" | ".join(words), search_type="raw", config="english")
            rows = (
                Chunk.objects.filter(tenant_id=tenant_id, document__status="ready", search_vector=ts_query)
                .annotate(rank=SearchRank(F("search_vector"), ts_query))
                .select_related("document")
                .order_by("-rank")[:limit]
            )
    return [
        {
            "document_id": row.document_id,
            "document": row.document.title,
            "section": row.heading,
            "text": row.text,
        }
        for row in rows
    ]
