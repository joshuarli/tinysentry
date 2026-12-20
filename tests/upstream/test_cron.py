"""Live cron monitor failure and recovery assertions."""

import json
from typing import Literal
from uuid import UUID, uuid4

import httpx
import sentry_sdk
from sentry_sdk.crons import capture_checkin
from population_snapshot import Snapshot
from test_01_basics import SENTRY_TEST_HOST, poll_for_response
from test_compact import local_dsn

pytest_plugins = ["test_01_basics"]


def test_cron_failure_and_recovery(
    client_login: tuple[httpx.Client, httpx.Response],
    snapshot: Snapshot,
) -> None:
    client, _ = client_login
    sentry_sdk.init(
        dsn=local_dsn(client), default_integrations=False, environment="production"
    )
    slug = f"cron-{uuid4().hex}"
    endpoint = f"{SENTRY_TEST_HOST}/api/0/projects/sentry/internal/monitors/{slug}/"
    config = {"schedule": {"type": "interval", "value": 1, "unit": "hour"}}

    def check_in(status: Literal["error", "ok"]) -> None:
        check_in_id = capture_checkin(
            monitor_slug=slug, status=status, monitor_config=config
        )
        sentry_sdk.flush(timeout=5)
        poll_for_response(
            f"{endpoint}checkins/",
            client,
            lambda body: any(
                UUID(row["id"]) == UUID(check_in_id) and row["status"] == status
                for row in json.loads(body)
            ),
        )
        monitor = poll_for_response(
            endpoint,
            client,
            lambda body: any(
                env["name"] == "production"
                and env["status"] == status
                and (env["activeIncident"] is not None) == (status == "error")
                for env in json.loads(body)["environments"]
            ),
        ).json()
        environment = next(env for env in monitor["environments"] if env["name"] == "production")
        snapshot.facts[f"cron_{status}"] = (
            f"{environment['status']}/{environment['activeIncident'] is not None}"
        )

    check_in("error")
    check_in("ok")
