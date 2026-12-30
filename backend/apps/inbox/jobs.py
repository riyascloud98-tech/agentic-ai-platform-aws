from apps.jobs.queue import handler

from .services import execute_approval


@handler("execute_approval")
def run_execute_approval(payload: dict) -> None:
    execute_approval(payload["approval_id"])
