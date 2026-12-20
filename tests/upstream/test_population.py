"""Live SDK population assertions against the pinned upstream environment."""

import json
import time
from pathlib import Path
from uuid import uuid4

import httpx
import sentry_sdk
from sentry_sdk import logger
from test_01_basics import poll_for_response
from test_compact import API, issue, local_dsn

pytest_plugins = ["test_01_basics"]


def test_population(client_login: tuple[httpx.Client, httpx.Response]) -> None:
    client, _ = client_login
    sentry_sdk.init(
        dsn=local_dsn(client),
        default_integrations=False,
        traces_sample_rate=1.0,
        enable_logs=True,
    )
    run = uuid4().hex
    start = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(time.time() - 60))
    cases = [
        ("repeat_first", ValueError("synthetic repeat first"), "repeat"),
        ("repeat_second", ValueError("synthetic repeat second"), "repeat"),
        ("distinct", RuntimeError("synthetic distinct"), "distinct"),
        ("attachment", KeyError("synthetic attachment"), "attachment"),
    ]
    captured = []
    with sentry_sdk.start_transaction(op="task", name="population") as transaction:
        trace = transaction.trace_id
        with sentry_sdk.start_span(op="population.outer", description="outer") as outer:
            with sentry_sdk.start_span(op="population.inner", description="inner") as inner:
                logger.info("synthetic population log {run}", run=run)
                for label, error, fingerprint in cases:
                    with sentry_sdk.new_scope() as scope:
                        scope.fingerprint = [run, fingerprint]
                        if label == "attachment":
                            scope.add_attachment(bytes=b"synthetic attachment\n", filename="synthetic.txt")
                        event_id = sentry_sdk.capture_exception(error)
                    assert event_id is not None
                    captured.append((label, str(error), event_id))
    sentry_sdk.flush(timeout=5)

    observations = []
    for label, message, event_id in captured:
        group = issue(client, event_id, message)
        observations.append({"case": label, "group": group, "message": message})
    groups = {row["case"]: row["group"] for row in observations}
    assert groups["repeat_first"] == groups["repeat_second"]
    assert len({groups["repeat_first"], groups["distinct"], groups["attachment"]}) == 3

    attachment_event = captured[-1][2]
    attachments = poll_for_response(
        f"{API}/projects/sentry/internal/events/{attachment_event}/attachments/",
        client,
        lambda body: any(item["name"] == "synthetic.txt" for item in json.loads(body)),
    ).json()
    assert [(item["name"], item["size"]) for item in attachments] == [
        ("synthetic.txt", len(b"synthetic attachment\n"))
    ]

    end = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(time.time() + 60))
    endpoint = f"{API}/organizations/sentry/events/?project=1&start={start}&end={end}&per_page=100"
    spans = poll_for_response(
        f"{endpoint}&dataset=spans&field=trace&field=id&field=span.parent_span_id&field=span.description",
        client,
        lambda body: {outer.span_id, inner.span_id} <= {
            row["id"] for row in json.loads(body)["data"] if row["trace"] == trace
        },
    ).json()["data"]
    by_id = {row["id"]: row for row in spans if row["trace"] == trace}
    assert by_id[outer.span_id]["span.description"] == "outer"
    assert by_id[inner.span_id]["span.description"] == "inner"
    assert by_id[inner.span_id]["span.parent_span_id"] == outer.span_id
    poll_for_response(
        f"{endpoint}&dataset=ourlogs&field=message&field=sentry.item_id",
        client,
        lambda body: any(
            row["message"] == f"synthetic population log {run}"
            for row in json.loads(body)["data"]
        ),
    )
    Path("population.json").write_text(json.dumps({"schema": 1, "events": observations}) + "\n")
