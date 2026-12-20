"""Check access before login and after the last authenticated parity probe."""

from collections.abc import Iterator

import httpx
import pytest
from population_snapshot import Snapshot
from test_01_basics import SENTRY_TEST_HOST

pytest_plugins = ["test_01_basics"]

KEYS = f"{SENTRY_TEST_HOST}/api/0/projects/sentry/internal/keys/"


@pytest.fixture(scope="session")
def signed_in(
    authenticated_session: tuple[httpx.Cookies, httpx.Response],
    snapshot: Snapshot,
) -> Iterator[httpx.Client]:
    cookies, _ = authenticated_session
    with httpx.Client(cookies=cookies, headers={"Referer": SENTRY_TEST_HOST}) as client:
        yield client
        logout = client.delete(
            f"{SENTRY_TEST_HOST}/api/0/auth/", headers={"X-CSRFToken": client.cookies["sc"]}
        )
        assert logout.status_code == 204
        after = client.get(KEYS).status_code
        assert after == 401
        snapshot.facts["logout"] = f"{logout.status_code}/{after}"


def test_anonymous_access(snapshot: Snapshot) -> None:
    status = httpx.get(KEYS).status_code
    assert status == 401
    snapshot.facts["anonymous"] = str(status)


def test_authenticated_access(signed_in: httpx.Client, snapshot: Snapshot) -> None:
    status = signed_in.get(KEYS).status_code
    assert status == 200
    snapshot.facts["authenticated"] = str(status)
