import sentry_sdk

sentry_sdk.init(
    default_integrations=False,
    release="tinysentry@1.0.0",
    environment="fixture",
    server_name="fixture",
)
for message in ("tinysentry-python", "tinysentry-python", "tinysentry-control"):
    with sentry_sdk.new_scope() as scope:
        scope.fingerprint = [message]
        print(sentry_sdk.capture_exception(ValueError(message)))
sentry_sdk.flush(timeout=10)
