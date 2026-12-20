"""Live SDK assertions against the pinned upstream pytest environment."""

import json
import re
import time
from uuid import uuid4

import httpx
import sentry_sdk
from sentry_sdk import logger
from test_01_basics import SENTRY_TEST_HOST, get_sentry_dsn, poll_for_response

pytest_plugins = ["test_01_basics"]

API = f"{SENTRY_TEST_HOST}/api/0"


def local_dsn(client: httpx.Client) -> str:
    dsn = get_sentry_dsn(client)
    if not re.fullmatch(r"http://[0-9a-f]{32}@127\.0\.0\.1:9000/[1-9][0-9]*", dsn):
        raise ValueError("unexpected SDK destination")
    return dsn


def issue(client: httpx.Client, event_id: str, message: str) -> str:
    event = poll_for_response(
        f"{API}/projects/sentry/internal/events/{event_id}/", client
    ).json()
    assert event["eventID"] == event_id
    assert event["metadata"]["value"] == message
    group = event["groupID"]
    assert group.isdecimal() and int(group) > 0
    result = poll_for_response(f"{API}/issues/{group}/", client).json()
    assert result["id"] == group and result["project"]["slug"] == "internal"
    return group


def test_prepared_login(client_login: tuple[httpx.Client, httpx.Response]) -> None:
    client, _ = client_login
    local_dsn(client)


def test_first_issue(client_login: tuple[httpx.Client, httpx.Response]) -> None:
    client, _ = client_login
    sentry_sdk.init(dsn=local_dsn(client), default_integrations=False)
    message = f"first-{uuid4().hex}"
    event_id = sentry_sdk.capture_exception(ValueError(message))
    assert event_id is not None
    sentry_sdk.flush(timeout=5)
    issue(client, event_id, message)


def test_mixed(client_login: tuple[httpx.Client, httpx.Response]) -> None:
    client, _ = client_login
    sentry_sdk.init(
        dsn=local_dsn(client),
        default_integrations=False,
        traces_sample_rate=1.0,
        enable_logs=True,
    )
    events: dict[str, str] = {}
    traces: set[str] = set()
    start = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
    started = time.monotonic()
    for index in range(61):
        time.sleep(max(0, started + index * 5 - time.monotonic()))
        assert time.monotonic() < started + index * 5 + 5, "missed send interval"
        message = f"mixed-{uuid4().hex}"
        with sentry_sdk.start_transaction(op="task", name="compact") as transaction:
            traces.add(transaction.trace_id)
            logger.info(message)
            with sentry_sdk.new_scope() as scope:
                scope.fingerprint = ["compact-mixed"]
                event_id = sentry_sdk.capture_exception(ValueError(message))
            assert event_id is not None
            events[event_id] = message
        sentry_sdk.flush(timeout=5)
    assert len(events) == len(traces) == 61
    groups = {issue(client, key, value) for key, value in events.items()}
    assert len(groups) == 1
    end = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
    endpoint = f"{API}/organizations/sentry/events/?project=1&start={start}&end={end}&per_page=100"
    poll_for_response(
        f"{endpoint}&dataset=spans&field=trace&field=id",
        client,
        lambda body: traces <= {row["trace"] for row in json.loads(body)["data"]},
    )
    poll_for_response(
        f"{endpoint}&dataset=ourlogs&field=message&field=sentry.item_id",
        client,
        lambda body: set(events.values()) <= {
            row["message"] for row in json.loads(body)["data"]
        },
    )
