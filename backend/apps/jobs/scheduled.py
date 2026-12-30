"""Scheduled jobs. The worker calls schedule_due() every loop; dedupe keys make
sure each slot is enqueued once even with several workers running."""

from datetime import timedelta

from django.utils import timezone

from .models import Job
from .queue import enqueue, handler


def schedule_due() -> None:
    now = timezone.now()
    enqueue("purge_finished_jobs", dedupe_key=f"purge_finished_jobs:{now:%Y-%m-%dT%H}")
    enqueue("daily_digest", dedupe_key=f"daily_digest:{now:%Y-%m-%d}")


@handler("purge_finished_jobs")
def purge_finished_jobs(payload: dict) -> None:
    cutoff = timezone.now() - timedelta(days=7)
    Job.objects.filter(status__in=[Job.Status.DONE, Job.Status.FAILED], finished_at__lt=cutoff).delete()


@handler("daily_digest")
def daily_digest(payload: dict) -> None:
    from apps.inbox.services import write_daily_digest

    write_daily_digest()
