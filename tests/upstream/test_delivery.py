"""Check the application's response to a completed synthetic trial."""

import json
import time
from pathlib import Path

import httpx
from test_01_basics import poll_for_response
from test_compact import API

pytest_plugins = ["test_01_basics"]


def test_events(client_login: tuple[httpx.Client, httpx.Response]) -> None:
    client, _ = client_login
    expected = json.loads(Path(".work/tmp/expected.json").read_text())["events"]
    assert expected
    groups = {}
    timings = []
    for entry in expected:
        event_id = entry["id"]
        row = entry["expected"]
        started = time.monotonic_ns()
        if entry["kind"] in ("transaction", "log"):
            trace = row["trace"]
            endpoint = f"{API}/organizations/sentry/events/?project=1&statsPeriod=1h&query=trace%3A{trace}"
            if entry["kind"] == "transaction":
                poll_for_response(
                    f"{endpoint}&dataset=spans&field=id&field=trace&field=parent_span",
                    client,
                    lambda body: any(
                        span["trace"] == trace and span["id"] == row["child"]
                        and span["parent_span"] == row["parent"]
                        for span in json.loads(body)["data"]
                    ),
                )
            else:
                poll_for_response(
                    f"{endpoint}&dataset=ourlogs&field=trace&field=message&field=sentry.item_id",
                    client,
                    lambda body: any(
                        log["trace"] == trace and log["message"] == row["message"]
                        for log in json.loads(body)["data"]
                    ),
                )
            timings.append((time.monotonic_ns() - started) // 1000)
            continue
        assert entry["kind"] == "error"
        event = poll_for_response(
            f"{API}/projects/sentry/internal/events/{event_id}/", client
        ).json()
        timings.append((time.monotonic_ns() - started) // 1000)
        assert event["eventID"] == event_id
        assert event["metadata"]["value"] == row["message"]
        group = event["groupID"]
        assert group.isdecimal() and int(group) > 0
        assert groups.setdefault(row["group"], group) == group
    assert len(set(groups.values())) == len(groups)
    for group in groups.values():
        issue = poll_for_response(f"{API}/issues/{group}/", client).json()
        assert issue["id"] == group and issue["project"]["slug"] == "internal"
    Path(".work/tmp/lookup-us.json").write_text(json.dumps(timings))


def test_observer(client_login: tuple[httpx.Client, httpx.Response]) -> None:
    client, _ = client_login
    expected = json.loads(Path(".work/tmp/expected.json").read_text())
    event_id = expected.pop("id")
    event = poll_for_response(
        f"{API}/projects/sentry/internal/events/{event_id}/", client
    ).json()
    assert event["eventID"] == event_id
    for field, value in expected.items():
        assert event["context"][field] == value
