import logging
import signal
import time

from django.core.management.base import BaseCommand
from django.db import close_old_connections

from apps.jobs import queue
from apps.jobs.scheduled import schedule_due

log = logging.getLogger("worker")


class Command(BaseCommand):
    help = "Run the background worker: queued jobs plus scheduled jobs."

    def add_arguments(self, parser):
        parser.add_argument("--poll-seconds", type=float, default=2.0)
        parser.add_argument("--once", action="store_true", help="Run due jobs once and exit")

    def handle(self, *args, poll_seconds: float, once: bool, **options):
        stopping = False

        def stop(signum, frame):  # ECS sends SIGTERM before it stops a task
            nonlocal stopping
            stopping = True
            log.info("stop signal received, finishing the current job")

        signal.signal(signal.SIGTERM, stop)
        signal.signal(signal.SIGINT, stop)
        log.info("worker started")
        last_schedule = 0.0
        while not stopping:
            close_old_connections()
            if time.monotonic() - last_schedule > 60:
                schedule_due()
                queue.recover_stuck()
                last_schedule = time.monotonic()
            job = queue.claim_next()
            if job is not None:
                log.info("running job %s (%s)", job.id, job.kind)
                queue.run(job)
                continue
            if once:
                break
            time.sleep(poll_seconds)
        log.info("worker stopped")
