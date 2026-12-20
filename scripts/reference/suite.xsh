const BASE = "http://127.0.0.1:9000"

proc setup() {
  run uv export --frozen --no-emit-project --no-header --no-annotate --output-file ../upstream-requirements.txt --quiet
  run uv venv --allow-existing --python 3.12 ../pytest-env
  run uv pip sync --python ../pytest-env/bin/python --require-hashes --only-binary ":all:" --default-index "https://pypi.org/simple" ../upstream-requirements.txt
  run cp ../../../tests/upstream/pnpm-lock.yaml _integration-test/nodejs/pnpm-lock.yaml
  run pnpm --dir _integration-test/nodejs install --frozen-lockfile --ignore-scripts
}

proc suite(root: Path) {
  guard p".initialized".read_text()? == "feature-complete\n" else { fail "requires full-init" }
  guard p".env.custom".read_text()? == "COMPOSE_PROFILES=feature-complete\nSENTRY_BIND=127.0.0.1:9000\n" else {
    fail "unexpected profile or bind address"
  }
  let kafka = env.get_or("TINYSENTRY_KAFKA", "default")?
  guard kafka in ["default", "small"] else { fail "unexpected Kafka configuration" }
  let extra = if kafka == "small" { f":{root}/oci/kafka.json" } else { "" }
  let files = f"docker-compose.yml:{root}/oci/errors.json:{root}/oci/full.json{extra}"
  let paths = e"PATH"?
  let selected = [
    "test_initial_redirect", "test_asset_internal_rewrite", "test_memcached_django_cache",
    "test_valkey_sentry_cache", "test_receive_event", "test_cleanup_crons_running",
    "test_receive_transaction_events", "test_receive_user_feedback_events",
    "test_receive_metrics_events", "test_receive_logs_events",
  ]
  let cases = [f"_integration-test/test_01_basics.py::{name}" for name in selected]
  env ({COMPOSE_FILE: files, COMPOSE_PROJECT_NAME: "tinysentry", COMPOSE_PROFILES: "feature-complete",
        DOCKER_HOST: "unix:///var/run/docker.sock", SENTRY_BIND: "127.0.0.1:9000", SENTRY_TEST_HOST: BASE,
        PATH: f"{root}/.work/tmp/pytest-env/bin:{paths}"}) {
    run --timeout=1200s ../pytest-env/bin/pytest -q --tb=no @cases
  }
}

proc main() {
  let base = p".".resolve()?
  cd (p".work/tmp/tinysentry") {
    if args == ["setup"] {
      setup()
    } else if args == ["test"] {
      suite(base)
    } else {
      fail "expected setup or test"
    }
  }?
}

main()
