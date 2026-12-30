"""Split a Markdown / text document into passages for search."""

import re

MAX_CHARS = 1200


def split_into_chunks(text: str) -> list[tuple[str, str]]:
    """Return (heading, passage) pairs. Splits on Markdown headings, then on
    blank lines so each passage stays under MAX_CHARS."""
    chunks: list[tuple[str, str]] = []
    heading = ""
    buffer: list[str] = []

    def flush():
        body = "\n".join(buffer).strip()
        if body:
            chunks.append((heading, body))
        buffer.clear()

    for block in re.split(r"\n\s*\n", text.replace("\r\n", "\n")):
        block = block.strip()
        if not block:
            continue
        match = re.match(r"^#{1,6}\s+(.+)$", block.splitlines()[0])
        if match:
            flush()
            heading = match.group(1).strip()[:200]
            rest = "\n".join(block.splitlines()[1:]).strip()
            if rest:
                buffer.append(rest)
            continue
        if sum(len(b) for b in buffer) + len(block) > MAX_CHARS:
            flush()
        buffer.append(block[: MAX_CHARS * 2])
    flush()
    return chunks
