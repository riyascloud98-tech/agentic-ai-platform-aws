"""SupportPilot settings.

Every value comes from the environment, so the same image runs on a laptop
(docker compose) and on AWS (ECS injects plain values as env vars and secrets
from Secrets Manager). Nothing secret has a default.
"""

import os
from datetime import timedelta
from pathlib import Path

BASE_DIR = Path(__file__).resolve().parent.parent


def env(name: str, default: str | None = None) -> str | None:
    return os.environ.get(name, default)


def env_bool(name: str, default: bool = False) -> bool:
    return env(name, str(default)).lower() in ("1", "true", "yes", "on")


def env_list(name: str, default: str = "") -> list[str]:
    return [item.strip() for item in env(name, default).split(",") if item.strip()]


SECRET_KEY = env("DJANGO_SECRET_KEY")
if not SECRET_KEY:
    raise RuntimeError("DJANGO_SECRET_KEY is not set")

DEBUG = env_bool("DJANGO_DEBUG")
ALLOWED_HOSTS = env_list("DJANGO_ALLOWED_HOSTS", "localhost,127.0.0.1")
CSRF_TRUSTED_ORIGINS = env_list("DJANGO_CSRF_TRUSTED_ORIGINS")

# Which process this container is: "internal" (web UI API), "external"
# (partner API behind API Gateway) or "worker" (background jobs). One image,
# three roles - see docker/entrypoint.sh.
SERVICE_ROLE = env("SERVICE_ROLE", "internal")
ROOT_URLCONF = "supportpilot.urls_external" if SERVICE_ROLE == "external" else "supportpilot.urls_internal"

INSTALLED_APPS = [
    "django.contrib.admin",
    "django.contrib.auth",
    "django.contrib.contenttypes",
    "django.contrib.sessions",
    "django.contrib.messages",
    "django.contrib.staticfiles",
    "django.contrib.postgres",
    "rest_framework",
    "apps.accounts",
    "apps.knowledge",
    "apps.assistant",
    "apps.inbox",
    "apps.partner",
    "apps.jobs",
]

MIDDLEWARE = [
    # First: load balancer health checks call by IP, so they must be answered
    # before Django validates the Host header against ALLOWED_HOSTS.
    "supportpilot.health.HealthCheckMiddleware",
    "django.middleware.security.SecurityMiddleware",
    "django.contrib.sessions.middleware.SessionMiddleware",
    "django.middleware.common.CommonMiddleware",
    "django.middleware.csrf.CsrfViewMiddleware",
    "django.contrib.auth.middleware.AuthenticationMiddleware",
    "django.contrib.messages.middleware.MessageMiddleware",
    "django.middleware.clickjacking.XFrameOptionsMiddleware",
]

TEMPLATES = [
    {
        "BACKEND": "django.template.backends.django.DjangoTemplates",
        "DIRS": [],
        "APP_DIRS": True,
        "OPTIONS": {
            "context_processors": [
                "django.template.context_processors.request",
                "django.contrib.auth.context_processors.auth",
                "django.contrib.messages.context_processors.messages",
            ]
        },
    }
]

WSGI_APPLICATION = "supportpilot.wsgi.application"

DATABASES = {
    "default": {
        "ENGINE": "django.db.backends.postgresql",
        "HOST": env("DB_HOST", "localhost"),
        "PORT": env("DB_PORT", "5432"),
        "NAME": env("DB_NAME", "supportpilot"),
        "USER": env("DB_USER", "supportpilot"),
        "PASSWORD": env("DB_PASSWORD", ""),
        # 0 = close the connection after each request. Safe default for a
        # small database: idle connections never pile up across tasks.
        "CONN_MAX_AGE": int(env("DB_CONN_MAX_AGE", "0")),
        "OPTIONS": {"sslmode": env("DB_SSLMODE", "prefer")},
    }
}

# Valkey / Redis: cache + rate limiting. Optional - without it the app still
# runs (local memory cache, no shared rate limit).
REDIS_URL = env("REDIS_URL")
CACHES = {
    "default": (
        {"BACKEND": "django.core.cache.backends.redis.RedisCache", "LOCATION": REDIS_URL}
        if REDIS_URL
        else {"BACKEND": "django.core.cache.backends.locmem.LocMemCache"}
    )
}

AUTH_USER_MODEL = "accounts.User"
AUTH_PASSWORD_VALIDATORS = [
    {"NAME": "django.contrib.auth.password_validation.MinimumLengthValidator"},
    {"NAME": "django.contrib.auth.password_validation.CommonPasswordValidator"},
]

LANGUAGE_CODE = "en-us"
TIME_ZONE = "UTC"
USE_I18N = True
USE_TZ = True

STATIC_URL = "/django-static/"
STATIC_ROOT = BASE_DIR / "staticfiles"
DEFAULT_AUTO_FIELD = "django.db.models.BigAutoField"

# Uploaded help documents: S3 when S3_BUCKET is set, else a local folder.
S3_BUCKET = env("S3_BUCKET")
AWS_REGION = env("AWS_REGION", "ap-south-1")
MEDIA_ROOT = Path(env("MEDIA_ROOT", str(BASE_DIR / "media")))
MAX_UPLOAD_BYTES = int(env("MAX_UPLOAD_BYTES", str(1024 * 1024)))

REST_FRAMEWORK = {
    "DEFAULT_AUTHENTICATION_CLASSES": [
        "rest_framework_simplejwt.authentication.JWTAuthentication",
    ],
    "DEFAULT_PERMISSION_CLASSES": ["rest_framework.permissions.IsAuthenticated"],
    "DEFAULT_PAGINATION_CLASS": "rest_framework.pagination.LimitOffsetPagination",
    "PAGE_SIZE": 50,
}

SIMPLE_JWT = {
    "ACCESS_TOKEN_LIFETIME": timedelta(minutes=int(env("JWT_ACCESS_MINUTES", "30"))),
    "REFRESH_TOKEN_LIFETIME": timedelta(days=1),
    "SIGNING_KEY": env("JWT_SIGNING_KEY", SECRET_KEY),
}

# --- LLM gateway -----------------------------------------------------------
# fake      : offline, deterministic. No key, no cost. The default.
# anthropic : Claude API (ANTHROPIC_API_KEY).
# bedrock   : Claude on Amazon Bedrock, signed with the ECS task role.
LLM_PROVIDER = env("LLM_PROVIDER", "fake")
LLM_MODEL = env("LLM_MODEL", "claude-opus-5-6")
LLM_BEDROCK_MODEL = env("LLM_BEDROCK_MODEL", "global.anthropic.claude-opus-5-6")
LLM_BEDROCK_FALLBACK_MODEL = env("LLM_BEDROCK_FALLBACK_MODEL", "global.anthropic.claude-opus-4-8")
LLM_EFFORT = env("LLM_EFFORT", "medium")
LLM_MAX_TOKENS = int(env("LLM_MAX_TOKENS", "64000"))
AGENT_MAX_STEPS = int(env("AGENT_MAX_STEPS", "8"))
CHAT_RATE_LIMIT_PER_MINUTE = int(env("CHAT_RATE_LIMIT_PER_MINUTE", "30"))

# --- Security headers (the ALB / CloudFront terminates TLS) -----------------
SECURE_PROXY_SSL_HEADER = ("HTTP_X_FORWARDED_PROTO", "https")
SESSION_COOKIE_SECURE = not DEBUG
CSRF_COOKIE_SECURE = not DEBUG
SECURE_CONTENT_TYPE_NOSNIFF = True
X_FRAME_OPTIONS = "DENY"

LOGGING = {
    "version": 1,
    "disable_existing_loggers": False,
    "formatters": {
        "plain": {"format": "%(asctime)s %(levelname)s %(name)s %(message)s"},
    },
    "handlers": {"console": {"class": "logging.StreamHandler", "formatter": "plain"}},
    # stdout -> CloudWatch Logs via the ECS awslogs driver.
    "root": {"handlers": ["console"], "level": env("LOG_LEVEL", "INFO")},
}
