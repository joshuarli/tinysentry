"""Load upstream Django test settings without service fixtures or Redis teardown."""

from sentry.testutils.pytest.sentry import pytest_configure

__all__ = ["pytest_configure"]
