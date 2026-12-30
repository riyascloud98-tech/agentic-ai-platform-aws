"""External (partner) API: reached only through API Gateway -> VPC link -> internal ALB."""

from django.urls import include, path

from . import health

urlpatterns = [
    path("health/live", health.live),
    path("health/ready", health.ready),
    path("v1/", include("apps.partner.urls")),
]
