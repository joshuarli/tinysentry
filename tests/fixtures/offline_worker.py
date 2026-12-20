"""Exercise the scheduled tasks in the configured compact worker image."""

from unittest.mock import patch

from django.conf import settings
from sentry.runner import configure

configure()

from sentry.tasks import ai_agent_monitoring, beacon

assert settings.SENTRY_SELF_HOSTED and settings.SENTRY_AIR_GAP
assert settings.SENTRY_BEACON is False

with (
    patch.object(beacon, "get_install_id", return_value="synthetic"),
    patch.object(beacon, "should_skip_beacon", wraps=beacon.should_skip_beacon) as skipped,
    patch.object(beacon, "safe_urlopen") as request,
):
    beacon.send_beacon()
    skipped.assert_called_once_with("synthetic")
    request.assert_not_called()

with (
    patch.object(ai_agent_monitoring, "_fetch_openrouter_models") as first,
    patch.object(ai_agent_monitoring, "_fetch_models_dev_models") as second,
):
    ai_agent_monitoring.fetch_ai_model_metadata()
    first.assert_not_called()
    second.assert_not_called()
