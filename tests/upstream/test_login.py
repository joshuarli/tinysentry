"""Check access before login and after the last authenticated parity probe."""

from collections.abc import Iterator

import httpx
import pytest
from test_01_basics import SENTRY_TEST_HOST

pytest_plugins = ["test_01_basics"]

KEYS = f"{SENTRY_TEST_HOST}/api/0/projects/sentry/internal/keys/"


@pytest.fixture(scope="session")
def signed_in(
    authenticated_session: tuple[httpx.Cookies, httpx.Response],
) -> Iterator[httpx.Client]:
    cookies, _ = authenticated_session
    with httpx.Client(cookies=cookies, headers={"Referer": SENTRY_TEST_HOST}) as client:
        yield client
        logout = client.delete(
            f"{SENTRY_TEST_HOST}/api/0/auth/", headers={"X-CSRFToken": client.cookies["sc"]}
        )
        assert logout.status_code == 204
        assert client.get(KEYS).status_code == 401


def test_anonymous_access() -> None:
    assert httpx.get(KEYS).status_code == 401


def test_authenticated_access(signed_in: httpx.Client) -> None:
    assert signed_in.get(KEYS).status_code == 200
