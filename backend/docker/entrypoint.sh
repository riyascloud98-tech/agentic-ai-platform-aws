#!/bin/sh
# One image, three roles. ECS sets SERVICE_ROLE per service.
set -e

case "${SERVICE_ROLE:-internal}" in
  internal)
    # Only the internal API runs migrations, so two services never race.
    if [ "${RUN_MIGRATIONS:-true}" = "true" ]; then
      python manage.py migrate --noinput
    fi
    # Demo data (tenant, users, help articles, orders). Idempotent.
    if [ "${SEED_DEMO:-false}" = "true" ]; then
      python manage.py seed_demo
    fi
    exec gunicorn supportpilot.wsgi:application \
      --bind 0.0.0.0:"${PORT:-8001}" --worker-class gthread \
      --workers "${GUNICORN_WORKERS:-2}" --threads "${GUNICORN_THREADS:-8}" \
      --timeout 300 --graceful-timeout 30 --access-logfile -
    ;;
  external)
    exec gunicorn supportpilot.wsgi:application \
      --bind 0.0.0.0:"${PORT:-8000}" --worker-class gthread \
      --workers "${GUNICORN_WORKERS:-2}" --threads "${GUNICORN_THREADS:-4}" \
      --timeout 300 --graceful-timeout 30 --access-logfile -
    ;;
  worker)
    exec python manage.py run_worker
    ;;
  *)
    exec "$@"
    ;;
esac
