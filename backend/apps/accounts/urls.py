from django.urls import path
from rest_framework_simplejwt.views import TokenObtainPairView, TokenRefreshView

from . import views

urlpatterns = [
    path("login", TokenObtainPairView.as_view()),
    path("refresh", TokenRefreshView.as_view()),
    path("me", views.me),
    path("api-keys", views.api_keys),
    path("api-keys/<int:key_id>/revoke", views.revoke_api_key),
]
