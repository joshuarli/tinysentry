"""Check the application's response to a completed synthetic trial."""

import json
import re
import time
from concurrent.futures import ThreadPoolExecutor
from itertools import batched
from pathlib import Path
from typing import TypedDict

import httpx
from test_01_basics import poll_for_response
from test_compact import API

pytest_plugins = ["test_01_basics"]


class ExpectedEvent(TypedDict):
    kind: str
    id: str
    expected: dict[str, str]


def test_events(client_login: tuple[httpx.Client, httpx.Response]) -> None:
    client, _ = client_login
    expected: list[ExpectedEvent] = json.loads(Path(".work/tmp/expected.json").read_text())["events"]
    assert expected
    errors = [entry for entry in expected if entry["kind"] == "error"]
    groups: dict[str, str] = {}
    verified: list[str] = []
    timings: list[int] = []

    def check_error(entry: ExpectedEvent) -> tuple[str, str, str, int]:
        event_id = entry["id"]
        started = time.monotonic_ns()
        event = poll_for_response(
            f"{API}/projects/sentry/internal/events/{event_id}/", client
        ).json()
        elapsed = (time.monotonic_ns() - started) // 1000
        assert event["eventID"] == event_id
        assert event["metadata"]["value"] == entry["expected"]["message"]
        group = event["groupID"]
        assert group.isdecimal() and int(group) > 0
        return event_id, entry["expected"]["group"], group, elapsed

    def check_issue(group: str) -> None:
        issue = poll_for_response(f"{API}/issues/{group}/", client).json()
        assert issue["id"] == group and issue["project"]["slug"] == "internal"

    with ThreadPoolExecutor(max_workers=4) as pool:
        for event_id, key, group, elapsed in pool.map(check_error, errors):
            assert groups.setdefault(key, group) == group
            timings.append(elapsed)
            verified.append(f"error:{event_id}")
        assert len(set(groups.values())) == len(groups)
        list(pool.map(check_issue, groups.values()))

    def dataset_rows(body: str) -> list[dict[str, str | None]]:
        rows = json.loads(body)["data"]
        assert len(rows) < 100, "unexpected full page for at most 25 synthetic traces"
        return rows

    for kind in ("transaction", "log"):
        entries = [entry for entry in expected if entry["kind"] == kind]
        for batch in batched(entries, 25):
            traces = ",".join(entry["expected"]["trace"] for entry in batch)
            endpoint = (
                f"{API}/organizations/sentry/events/?project=1&statsPeriod=1h"
                f"&per_page=100&query=trace%3A%5B{traces}%5D"
            )
            started = time.monotonic_ns()
            if kind == "transaction":
                wanted = {
                    (row["trace"], row["child"], row["parent"])
                    for row in (entry["expected"] for entry in batch)
                }
                assert len(wanted) == len(batch)
                poll_for_response(
                    f"{endpoint}&dataset=spans&field=id&field=trace&field=parent_span",
                    client,
                    lambda body: wanted <= {
                        (span["trace"], span["id"], span["parent_span"])
                        for span in dataset_rows(body)
                    },
                )
            else:
                messages = {(entry["expected"]["trace"], entry["expected"]["message"]) for entry in batch}
                assert len(messages) == len(batch)
                poll_for_response(
                    f"{endpoint}&dataset=ourlogs&field=trace&field=message&field=sentry.item_id",
                    client,
                    lambda body: messages <= {
                        (log["trace"], log["message"]) for log in dataset_rows(body)
                    },
                )
            timings.append((time.monotonic_ns() - started) // 1000)
            verified.extend(f"{kind}:{entry['id']}" for entry in batch)

    assert len(verified) == len(expected)
    Path(".work/tmp/readback.json").write_text(json.dumps({"verified": verified, "lookup_us": timings}))


def test_observer(client_login: tuple[httpx.Client, httpx.Response]) -> None:
    client, _ = client_login
    expected = json.loads(Path(".work/tmp/expected.json").read_text())
    event_id = expected.pop("id")
    expected.update(expected.pop("metrics"))
    event = poll_for_response(
        f"{API}/projects/sentry/internal/events/{event_id}/", client
    ).json()
    assert event["eventID"] == event_id
    for field, value in expected.items():
        assert event["context"][field] == value


def test_live_probe(client_login: tuple[httpx.Client, httpx.Response]) -> None:
    client, _ = client_login
    probe = json.loads(Path(".work/tmp/expected.json").read_text())["probe"]
    trace = probe["trace"]
    event_id = probe["error"]
    profiler, chunk = probe["profiler"], probe["chunk"]
    for identifier in (trace, event_id, profiler, chunk):
        assert re.fullmatch("[0-9a-f]{32}", identifier)
    event = poll_for_response(
        f"{API}/projects/sentry/internal/events/{event_id}/", client
    ).json()
    assert event["eventID"] == event_id
    assert event["metadata"]["value"] == "synthetic observer probe"
    assert event["contexts"]["trace"]["trace_id"] == trace
    tags = {tag["key"]: tag["value"] for tag in event["tags"]}
    assert set(probe["tags"]) == {"revision", "trial", "runtime", "scenario", "configuration"}
    assert probe["tags"]["runtime"] == "compact"
    assert probe["tags"]["scenario"] == "django-orm"
    for name, size in (("trial", 32), ("revision", 40), ("configuration", 64)):
        assert re.fullmatch(rf"[a-f0-9]{{{size}}}", probe["tags"][name])
    assert probe["tags"].items() <= tags.items()
    lookup, queries = probe["spans"]
    assert lookup != queries
    expected = {(lookup, "internal project lookup"), (queries, "database round trips")}
    poll_for_response(
        f"{API}/organizations/sentry/events/?project=1&statsPeriod=1h&query=trace%3A{trace}"
        "&dataset=spans&field=id&field=trace&field=span.description&field=span.duration",
        client,
        lambda body: expected <= {
            (row["id"], row["span.description"])
            for row in json.loads(body)["data"]
            if row["trace"] == trace and row["span.duration"] > 0
        },
    )
    profile = poll_for_response(
        f"{API}/projects/sentry/internal/profiling/raw_chunks/{profiler}/{chunk}/", client
    ).json()
    assert profile["chunk_id"] == chunk
    assert profile["profiler_id"] == profiler
    assert profile["profile"]["samples"]
