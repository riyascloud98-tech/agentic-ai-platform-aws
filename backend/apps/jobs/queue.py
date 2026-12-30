"""A small Postgres job queue.

Workers claim one job at a time with SELECT ... FOR UPDATE SKIP LOCKED, so any
number of worker tasks can run side by side without taking the same job.
"""

import logging
import traceback
from collections.abc import Callable
from datetime import timedelta

from django.db import IntegrityError, transaction
from django.utils import timezone

from .models import Job

log = logging.getLogger(__name__)

HANDLERS: dict[str, Callable[[dict], None]] = {}


def handler(kind: str):
    """Register a function as the handler for a job kind."""

    def register(func):
        HANDLERS[kind] = func
        return func

    return register


def enqueue(kind: str, payload: dict | None = None, *, run_at=None, dedupe_key: str | None = None) -> Job | None:
    try:
        with transaction.atomic():
            return Job.objects.create(
                kind=kind,
                payload=payload or {},
                run_at=run_at or timezone.now(),
                dedupe_key=dedupe_key,
            )
    except IntegrityError:
        return None  # already enqueued for this dedupe_key


def claim_next() -> Job | None:
    with transaction.atomic():
        job = (
            Job.objects.select_for_update(skip_locked=True)
            .filter(status=Job.Status.QUEUED, run_at__lte=timezone.now())
            .order_by("run_at", "id")
            .first()
        )
        if job is None:
            return None
        job.status = Job.Status.RUNNING
        job.attempts += 1
        job.started_at = timezone.now()
        job.save(update_fields=["status", "attempts", "started_at"])
        return job


def run(job: Job) -> None:
    func = HANDLERS.get(job.kind)
    try:
        if func is None:
            raise LookupError(f"no handler for job kind {job.kind!r}")
        func(job.payload)
    except Exception as exc:  # noqa: BLE001 - every failure is recorded on the job
        log.error("job %s (%s) failed: %s", job.id, job.kind, exc)
        job.last_error = traceback.format_exc()[-4000:]
        if job.attempts < job.max_attempts:
            job.status = Job.Status.QUEUED
            job.run_at = timezone.now() + timedelta(seconds=30 * job.attempts)
        else:
            job.status = Job.Status.FAILED
            job.finished_at = timezone.now()
    else:
        job.status = Job.Status.DONE
        job.finished_at = timezone.now()
    job.save(update_fields=["status", "run_at", "last_error", "finished_at"])


def run_pending(limit: int = 100) -> int:
    """Run queued jobs until none are due (used by tests and the worker)."""
    count = 0
    while count < limit and (job := claim_next()) is not None:
        run(job)
        count += 1
    return count


def recover_stuck(older_than: timedelta = timedelta(minutes=15)) -> int:
    """Requeue jobs left 'running' by a worker that was stopped mid-job."""
    cutoff = timezone.now() - older_than
    return Job.objects.filter(status=Job.Status.RUNNING, started_at__lt=cutoff).update(status=Job.Status.QUEUED)
