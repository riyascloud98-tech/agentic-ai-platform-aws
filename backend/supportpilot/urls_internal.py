"""Internal API: used by the web app. Reached through the public ALB at /api/."""

from django.contrib import admin
from django.urls import include, path

from . import health

urlpatterns = [
    path("health/live", health.live),
    path("health/ready", health.ready),
    path("api/admin/", admin.site.urls),
    path("api/auth/", include("apps.accounts.urls")),
    path("api/knowledge/", include("apps.knowledge.urls")),
    path("api/chat/", include("apps.assistant.urls")),
    path("api/inbox/", include("apps.inbox.urls")),
]
