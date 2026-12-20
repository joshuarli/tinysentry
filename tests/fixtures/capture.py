"""Produce synthetic SDK envelopes without contacting an ingestion endpoint."""

import json

import sentry_sdk
from sentry_sdk import logger
from sentry_sdk.envelope import Envelope
from sentry_sdk.transport import Transport


class Capture(Transport):
    def capture_envelope(self, envelope: Envelope) -> None:
        for item in envelope.items:
            if item.type == "event":
                print(json.dumps(item.get_event()))
            elif item.type in ("transaction", "log"):
                print(json.dumps(item.payload.json))


sentry_sdk.init(
    dsn="http://0123456789abcdef0123456789abcdef@127.0.0.1/1",
    transport=Capture(),
    default_integrations=False,
    include_local_variables=False,
    server_name="fixture",
    environment="synthetic",
    release="checkout@1.0.0",
    traces_sample_rate=1.0,
    enable_logs=True,
)


def checkout(error: Exception) -> None:
    try:
        raise error
    except Exception:
        sentry_sdk.capture_exception()


checkout(ValueError("synthetic checkout"))
with sentry_sdk.new_scope() as scope:
    scope.set_extra("detail", "synthetic payload " * 128)
    checkout(TimeoutError("synthetic timeout"))
checkout(RuntimeError("synthetic payment"))
with sentry_sdk.start_transaction(name="checkout", op="task"):
    with sentry_sdk.start_span(op="db", name="read"):
        logger.info("synthetic checkout")
sentry_sdk.flush(timeout=5)
