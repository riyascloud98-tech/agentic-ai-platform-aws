from django.conf import settings

from .base import Provider, TurnResult


def get_provider() -> Provider:
    if settings.LLM_PROVIDER == "fake":
        from .fake import FakeProvider

        return FakeProvider()
    if settings.LLM_PROVIDER in ("anthropic", "bedrock"):
        from .claude import ClaudeProvider

        return ClaudeProvider(settings.LLM_PROVIDER)
    raise RuntimeError(f"unknown LLM_PROVIDER {settings.LLM_PROVIDER!r}")


__all__ = ["Provider", "TurnResult", "get_provider"]
