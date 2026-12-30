from django.urls import path

from . import views

urlpatterns = [
    path("conversations", views.conversations),
    path("conversations/<int:conversation_id>", views.conversation_detail),
    path("conversations/<int:conversation_id>/messages", views.send_message),
]
