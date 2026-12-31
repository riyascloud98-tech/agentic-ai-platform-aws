"""Health checks for the load balancer and ECS.

/health/live  - the process is up. No database call, so a slow database never
                makes the ALB kill healthy tasks.
/health/ready - the database (and Valkey, when configured) answer.
"""

from django.conf import settings
from django.core.cache import cache
from django.db import connection
from django.http import JsonResponse


def live(request):
    return JsonResponse({"status": "ok", "role": settings.SERVICE_ROLE})


def ready(request):
    checks = {}
    try:
        with connection.cursor() as cursor:
            cursor.execute("SELECT 1")
        checks["database"] = "ok"
    except Exception:  # noqa: BLE001 - report, don't raise
        checks["database"] = "error"
    if settings.REDIS_URL:
        try:
            cache.set("health:ping", "1", 5)
            checks["cache"] = "ok" if cache.get("health:ping") == "1" else "error"
        except Exception:  # noqa: BLE001
            checks["cache"] = "error"
    healthy = all(value == "ok" for value in checks.values())
    return JsonResponse({"status": "ok" if healthy else "degraded", **checks}, status=200 if healthy else 503)


class HealthCheckMiddleware:
    """Answer /health/* before any Host-header check.

    ALB target health checks and ECS container checks send the task's IP as
    the Host header, which is not (and should not be) in ALLOWED_HOSTS."""

    def __init__(self, get_response):
        self.get_response = get_response

    def __call__(self, request):
        if request.path == "/health/live":
            return live(request)
        if request.path == "/health/ready":
            return ready(request)
        return self.get_response(request)
