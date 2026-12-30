import time

from django.core.cache import cache


def allow(key: str, limit_per_minute: int) -> bool:
    """Fixed-window counter in Valkey/Redis, shared by every API task."""
    if limit_per_minute <= 0:
        return True
    window = int(time.time() // 60)
    cache_key = f"rl:{key}:{window}"
    if cache.add(cache_key, 1, timeout=70):
        return True
    try:
        count = cache.incr(cache_key)
    except ValueError:  # expired between add() and incr()
        cache.add(cache_key, 1, timeout=70)
        return True
    return count <= limit_per_minute
