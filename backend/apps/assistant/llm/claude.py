"""Claude through the official Anthropic SDK: the Claude API or Amazon Bedrock."""

import contextlib
import logging
from collections.abc import Iterator

import anthropic
from anthropic import BetaFallbackState, BetaRefusalFallbackMiddleware
from django.conf import settings

from .base import Event, TurnResult

log = logging.getLogger(__name__)

MAX_JSON_RETRIES = 2


class ClaudeProvider:
    def __init__(self, platform: str):
        self.platform = platform
        if platform == "bedrock":
            # Signed with the ECS task role (no keys in the app). Bedrock has no
            # server-side fallbacks, so the SDK middleware retries a refused
            # request on the fallback model instead.
            self.client = anthropic.AnthropicBedrock(
                aws_region=settings.AWS_REGION,
                middleware=[BetaRefusalFallbackMiddleware([{"model": settings.LLM_BEDROCK_FALLBACK_MODEL}])],
            )
            self.model = settings.LLM_BEDROCK_MODEL
            self.extra: dict = {}
            # One state per agent run (one provider per run): once a turn falls
            # back, the rest of the run stays on the model that accepted.
            self.fallback_state = BetaFallbackState()
        else:
            # ANTHROPIC_API_KEY (or an `ant auth login` profile) from the environment.
            self.client = anthropic.Anthropic()
            self.model = settings.LLM_MODEL
            # On a policy decline the API re-runs the turn on a fallback model.
            self.extra = {"betas": ["server-side-fallback-2026-07-01"], "fallbacks": "default"}
            self.fallback_state = contextlib.nullcontext()
        self.name = f"claude-{platform}"

    def stream_turn(self, *, system: str, messages: list[dict], tools: list[dict]) -> Iterator[Event]:
        # Tool inputs stream as they are generated; the agent validates every
        # input before it runs a tool.
        tools = [{**tool, "eager_input_streaming": True} for tool in tools]
        attempt = 0
        while True:
            try:
                with (
                    self.fallback_state,
                    self.client.beta.messages.stream(
                        model=self.model,
                        max_tokens=settings.LLM_MAX_TOKENS,
                        system=[{"type": "text", "text": system, "cache_control": {"type": "ephemeral"}}],
                        messages=messages,
                        tools=tools,
                        thinking={"type": "adaptive"},
                        output_config={"effort": settings.LLM_EFFORT},
                        **self.extra,
                    ) as stream,
                ):
                    for event in stream:
                        if event.type == "text":
                            yield ("text", event.text)
                    final = stream.get_final_message()
                break
            except ValueError:
                # Tool-input JSON the SDK could not parse at all. API errors are
                # not ValueError, so they propagate. Re-issue the turn.
                attempt += 1
                if attempt > MAX_JSON_RETRIES:
                    raise
                log.warning("unparseable tool input, retrying the turn (%s)", attempt)
                yield ("reset", None)

        content = [block.to_dict(mode="json", exclude_none=True) for block in final.content]
        usage = final.usage.to_dict(mode="json", exclude_none=True) if final.usage else {}
        yield (
            "final",
            TurnResult(
                content=prepare_for_replay(content),
                stop_reason=final.stop_reason or "end_turn",
                model=final.model,
                usage=usage,
            ),
        )


def prepare_for_replay(content: list[dict]) -> list[dict]:
    """After a mid-output fallback, blocks of the declined attempt that come
    before the last `fallback` block must not be echoed back (except text)."""
    last = max((i for i, b in enumerate(content) if b.get("type") == "fallback"), default=None)
    if last is None:
        return content
    dropped = {"thinking", "redacted_thinking", "tool_use"}
    return [b for i, b in enumerate(content) if i >= last or b.get("type") not in dropped]
