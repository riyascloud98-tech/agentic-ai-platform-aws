# syntax=docker/dockerfile:1
FROM python:3.12-slim AS base

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PIP_NO_CACHE_DIR=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1

WORKDIR /app

COPY requirements.txt .
RUN pip install -r requirements.txt

COPY . .
RUN sed -i 's/\r$//' docker/entrypoint.sh \
    && chmod +x docker/entrypoint.sh \
    && DJANGO_SECRET_KEY=build-only python manage.py collectstatic --noinput \
    && useradd --uid 10001 --no-create-home --shell /usr/sbin/nologin app \
    && mkdir -p /app/media && chown app /app/media

# Never run as root in the container.
USER app

EXPOSE 8000 8001
HEALTHCHECK --interval=30s --timeout=3s --start-period=20s \
  CMD python -c "import os,urllib.request; r=os.environ.get('SERVICE_ROLE','internal'); r=='worker' or urllib.request.urlopen('http://127.0.0.1:%s/health/live' % os.environ.get('PORT', '8001' if r=='internal' else '8000'), timeout=2)"

ENTRYPOINT ["docker/entrypoint.sh"]

# Test image: same code plus test tools (used by CI and `make test`).
FROM base AS test
USER root
COPY requirements-dev.txt .
RUN pip install -r requirements-dev.txt
USER app
ENTRYPOINT []
CMD ["pytest", "-q"]
