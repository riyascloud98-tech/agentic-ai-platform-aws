from django.apps import AppConfig


class JobsConfig(AppConfig):
    name = "apps.jobs"
    label = "jobs"

    def ready(self):
        from . import scheduled  # noqa: F401 - registers the scheduled job handlers
