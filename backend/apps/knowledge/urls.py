from django.urls import path

from . import views

urlpatterns = [
    path("documents", views.list_documents),
    path("documents/upload", views.upload_document),
    path("documents/<int:document_id>", views.delete_document),
    path("search", views.search_documents),
]
