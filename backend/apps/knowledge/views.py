import uuid

from django.conf import settings
from rest_framework import serializers, status
from rest_framework.decorators import api_view, parser_classes, permission_classes
from rest_framework.parsers import MultiPartParser
from rest_framework.response import Response

from apps.accounts.permissions import HasTenant, IsTenantAdmin
from apps.jobs.queue import enqueue

from . import storage
from .models import Document
from .search import search

ALLOWED_SUFFIXES = (".md", ".txt")


class DocumentSerializer(serializers.ModelSerializer):
    class Meta:
        model = Document
        fields = ["id", "title", "size_bytes", "status", "chunk_count", "error", "created_at"]


@api_view(["GET"])
@permission_classes([HasTenant])
def list_documents(request):
    docs = Document.objects.filter(tenant=request.user.tenant).order_by("-created_at")
    return Response(DocumentSerializer(docs, many=True).data)


@api_view(["POST"])
@permission_classes([IsTenantAdmin])
@parser_classes([MultiPartParser])
def upload_document(request):
    upload = request.FILES.get("file")
    if upload is None:
        return Response({"detail": "file is required"}, status=status.HTTP_400_BAD_REQUEST)
    if not upload.name.lower().endswith(ALLOWED_SUFFIXES):
        return Response({"detail": "only .md and .txt files"}, status=status.HTTP_400_BAD_REQUEST)
    if upload.size > settings.MAX_UPLOAD_BYTES:
        return Response({"detail": "file is too large"}, status=status.HTTP_400_BAD_REQUEST)
    data = upload.read()
    try:
        data.decode("utf-8")
    except UnicodeDecodeError:
        return Response({"detail": "file must be UTF-8 text"}, status=status.HTTP_400_BAD_REQUEST)
    title = (request.data.get("title") or upload.name.rsplit(".", 1)[0]).strip()[:200]
    key = f"tenants/{request.user.tenant_id}/documents/{uuid.uuid4().hex}.txt"
    storage.put(key, data)
    document = Document.objects.create(tenant=request.user.tenant, title=title, storage_key=key, size_bytes=len(data))
    enqueue("ingest_document", {"document_id": document.id})
    return Response(DocumentSerializer(document).data, status=status.HTTP_201_CREATED)


@api_view(["DELETE"])
@permission_classes([IsTenantAdmin])
def delete_document(request, document_id: int):
    document = Document.objects.filter(tenant=request.user.tenant, id=document_id).first()
    if document is None:
        return Response(status=status.HTTP_404_NOT_FOUND)
    storage.delete(document.storage_key)
    document.delete()
    return Response(status=status.HTTP_204_NO_CONTENT)


@api_view(["GET"])
@permission_classes([HasTenant])
def search_documents(request):
    return Response(search(request.user.tenant_id, request.query_params.get("q", "")))
