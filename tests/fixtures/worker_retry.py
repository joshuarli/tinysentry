"""Run the pinned worker's retry example in an isolated test installation."""

import time

from sentry.runner import configure

configure()

from sentry.taskworker.tasks.examples import retry_state
from sentry.utils.redis import redis_clusters

redis = redis_clusters.get("default")
key = "no-retries-remaining"
assert redis.get(key) is None, "retry marker already exists"
retry_state.delay()
for _ in range(60):
    if redis.get(key) in (b"1", "1", 1):
        redis.delete(key)
        break
    time.sleep(0.5)
else:
    raise AssertionError("worker never reached the terminal retry")
