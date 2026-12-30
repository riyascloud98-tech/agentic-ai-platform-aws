from django.apps import AppConfig


class InboxConfig(AppConfig):
    name = "apps.inbox"
    label = "inbox"

    def ready(self):
        from . import jobs  # noqa: F401 - registers this app's job handlers
