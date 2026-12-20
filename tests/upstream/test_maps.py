"""Live JavaScript source map regression against the pinned upstream."""

import json
from uuid import uuid4

import httpx
import sentry_sdk
from population_snapshot import Snapshot
from test_01_basics import SENTRY_TEST_HOST, poll_for_response
from test_compact import local_dsn

pytest_plugins = ["test_01_basics"]

API = f"{SENTRY_TEST_HOST}/api/0"


def test_javascript_source_map(
    client_login: tuple[httpx.Client, httpx.Response], snapshot: Snapshot
) -> None:
    client, login = client_login
    release = f"maps-{uuid4().hex}"
    headers = {"Referer": SENTRY_TEST_HOST, "X-CSRFToken": login.cookies["sc"]}
    response = client.post(
        f"{API}/organizations/sentry/releases/",
        json={"version": release, "projects": ["internal"]},
        headers=headers,
        timeout=30,
    )
    assert response.status_code == 201, response.text

    throw_line = "  throw new Error('synthetic');"
    source_map = json.dumps({
        "version": 3,
        "file": "app.min.js",
        "sources": ["original.js"],
        "sourcesContent": ["function originalFunction() {\n" + throw_line + "\n}"],
        "names": ["originalFunction"],
        "mappings": "AAAA,SAASA,IACP",
    })
    files = {
        "~/app.min.js": "function a(){throw new Error('synthetic')}\n//# sourceMappingURL=app.min.js.map",
        "~/app.min.js.map": source_map,
    }
    for name, contents in files.items():
        response = client.post(
            f"{API}/projects/sentry/internal/releases/{release}/files/",
            data={"name": name},
            files={"file": (name.rsplit("/", 1)[-1], contents)},
            headers=headers,
            timeout=30,
        )
        assert response.status_code == 201, response.text

    sentry_sdk.init(dsn=local_dsn(client), default_integrations=False)
    event_id = sentry_sdk.capture_event({
        "platform": "javascript",
        "release": release,
        "exception": {"values": [{
            "type": "Error",
            "value": "synthetic",
            "stacktrace": {"frames": [{
                "filename": "https://example.invalid/app.min.js",
                "abs_path": "https://example.invalid/app.min.js",
                "function": "a",
                "lineno": 1,
                "colno": 14,
                "in_app": True,
            }]},
        }]},
    })
    assert event_id is not None
    sentry_sdk.flush(timeout=5)
    event = poll_for_response(
        f"{API}/projects/sentry/internal/events/{event_id}/", client
    ).json()
    exception = next(entry for entry in event["entries"] if entry["type"] == "exception")
    frame = exception["data"]["values"][0]["stacktrace"]["frames"][0]
    assert frame["filename"].endswith("original.js"), frame
    assert frame["function"] == "originalFunction", frame
    assert (frame["lineNo"], frame["colNo"]) == (2, 3), frame
    assert [2, throw_line] in frame["context"], frame
    snapshot.facts["source_map"] = (
        f"{frame['filename'].split('/')[-1]}:{frame['function']}:{frame['lineNo']}:{frame['colNo']}"
    )
