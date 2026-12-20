"""One outbound SDK trace, profile and synthetic error from the candidate web image."""

import json
import sys
import time
from threading import Event, Lock

import sentry_sdk
from django.apps import apps
from django.db import connection
from sentry.runner import configure
from sentry_sdk.envelope import Envelope
from sentry_sdk.transport import HttpTransport

configure()

config = json.load(sys.stdin)
tags = config["tags"]
profiles: list[tuple[str, str]] = []
profile_sent = Event()
lock = Lock()
sent: list[str] = []


class ProbeTransport(HttpTransport):
    def capture_envelope(self, envelope: Envelope) -> None:
        if len(envelope.items) != 1:
            return
        item = envelope.items[0]
        with lock:
            if item.type not in {"event", "span", "profile_chunk"} or item.type in sent:
                return
            sent.append(item.type)
        super().capture_envelope(envelope)
        if item.type == "profile_chunk":
            chunk = json.loads(item.get_bytes())
            profiles.append((chunk["profiler_id"], chunk["chunk_id"]))
            profile_sent.set()


sentry_sdk.init(
    dsn=config["dsn"],
    transport=ProbeTransport,
    default_integrations=False,
    traces_sample_rate=1.0,
    profile_session_sample_rate=1.0,
    profile_lifecycle="manual",
    enable_backpressure_handling=False,
    send_client_reports=False,
    data_collection={"stack_frame_variables": False},
    release=tags["revision"],
    server_name="synthetic-candidate",
)
for key, value in tags.items():
    sentry_sdk.set_tag(key, value)

sentry_sdk.profiler.start_profiler()
with sentry_sdk.start_span(name="tinysentry.live") as transaction:
    with sentry_sdk.start_span(name="internal project lookup") as lookup:
        assert apps.get_model("sentry", "Project").objects.filter(id=1, slug="internal").exists()
    with sentry_sdk.start_span(name="database round trips") as queries:
        with connection.cursor() as cursor:
            for _ in range(20):
                cursor.execute("SELECT 1")
                assert cursor.fetchone() == (1,)
    with sentry_sdk.start_span(name="synthetic sampling window"):
        time.sleep(0.2)
    error = sentry_sdk.capture_exception(RuntimeError("synthetic observer probe"))
sentry_sdk.profiler.stop_profiler()
assert profile_sent.wait(12), sent
sentry_sdk.flush(timeout=10)
assert error and sorted(sent) == ["event", "profile_chunk", "span"]
print(json.dumps({
    "error": error,
    "trace": transaction.trace_id,
    "spans": [lookup.span_id, queries.span_id],
    "profiler": profiles[0][0],
    "chunk": profiles[0][1],
    "tags": tags,
}))
