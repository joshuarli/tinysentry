"""Live SDK population assertions against the pinned upstream environment."""

import json
import time
from uuid import uuid4

import httpx
import sentry_sdk
from sentry_sdk import logger
from population_snapshot import Snapshot
from test_01_basics import poll_for_response
from test_compact import API, local_dsn

pytest_plugins = ["test_01_basics"]


def test_population(
    client_login: tuple[httpx.Client, httpx.Response], snapshot: Snapshot
) -> None:
    client, _ = client_login
    sentry_sdk.init(
        dsn=local_dsn(client),
        default_integrations=False,
        traces_sample_rate=1.0,
        enable_logs=True,
    )
    run = uuid4().hex
    metrics = {f"cart_{kind}_{run}" for kind in ("count", "latency", "depth")}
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
        with sentry_sdk.start_span(op="population.outer", name="outer") as outer:
            with sentry_sdk.start_span(op="population.inner", name="inner") as inner:
                logger.info("synthetic population log {run}", run=run)
                sentry_sdk.metrics.count(f"cart_count_{run}", 5)
                sentry_sdk.metrics.distribution(f"cart_latency_{run}", 15.0, unit="millisecond")
                sentry_sdk.metrics.gauge(f"cart_depth_{run}", 3.0)
                for label, error, fingerprint in cases:
                    with sentry_sdk.new_scope() as scope:
                        scope.fingerprint = [run, fingerprint]
                        if label == "attachment":
                            scope.add_attachment(bytes=b"synthetic attachment\n", filename="synthetic.txt")
                        event_id = sentry_sdk.capture_exception(error)
                    assert event_id is not None
                    captured.append((label, str(error), event_id))
    sentry_sdk.flush(timeout=5)

    observations = snapshot.events
    for label, message, event_id in captured:
        event = poll_for_response(
            f"{API}/projects/sentry/internal/events/{event_id}/", client
        ).json()
        assert event["eventID"] == event_id
        assert event["metadata"]["value"] == message
        group = event["groupID"]
        assert group.isdecimal() and int(group) > 0
        issue = poll_for_response(f"{API}/issues/{group}/", client).json()
        assert issue["id"] == group and issue["project"]["slug"] == "internal"
        observations.append({"case": label, "group": group, "message": event["metadata"]["value"]})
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
    snapshot.facts["attachment"] = f"{attachments[0]['name']}:{attachments[0]['size']}"

    end = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(time.time() + 60))
    endpoint = f"{API}/organizations/sentry/events/?project=1&start={start}&end={end}&per_page=100"
    spans = poll_for_response(
        f"{endpoint}&dataset=spans&field=trace&field=id&field=parent_span&field=span.description",
        client,
        lambda body: {outer.span_id, inner.span_id} <= {
            row["id"] for row in json.loads(body)["data"] if row["trace"] == trace
        },
    ).json()["data"]
    by_id = {row["id"]: row for row in spans if row["trace"] == trace}
    assert by_id[outer.span_id]["span.description"] == "outer"
    assert by_id[inner.span_id]["span.description"] == "inner"
    assert by_id[inner.span_id]["parent_span"] == outer.span_id
    child = by_id[inner.span_id]
    parent = by_id[child["parent_span"]]
    snapshot.facts["span_parent"] = f"{child['span.description']}->{parent['span.description']}"
    logs = poll_for_response(
        f"{endpoint}&dataset=ourlogs&field=message&field=sentry.item_id",
        client,
        lambda body: any(
            row["message"] == f"synthetic population log {run}"
            for row in json.loads(body)["data"]
        ),
    ).json()["data"]
    messages = [row["message"].removesuffix(run) for row in logs if row["message"].endswith(run)]
    assert len(messages) == 1
    snapshot.facts["log"] = messages[0]
    rows = poll_for_response(
        f"{endpoint}&dataset=tracemetrics&field=metric.name&field=metric.type"
        "&field=count%28metric.name%29&referrer=api.explore.metric-options",
        client,
        lambda body: metrics <= {row["metric.name"] for row in json.loads(body)["data"]},
    ).json()["data"]
    for row in rows:
        if row["metric.name"] in metrics:
            name = row["metric.name"].removesuffix(f"_{run}")
            assert name not in snapshot.facts
            snapshot.facts[name] = row["metric.type"]
