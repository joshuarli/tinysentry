##! Application assertions shared across deployment backends.

## Select the pinned upstream integration cases relative to the initialized checkout.
export pure integration_cases() -> List[Str] {
  let selected = [
    "test_initial_redirect", "test_asset_internal_rewrite", "test_memcached_django_cache",
    "test_valkey_sentry_cache", "test_receive_event", "test_cleanup_crons_running",
    "test_receive_transaction_events", "test_receive_user_feedback_events",
    "test_receive_metrics_events", "test_receive_logs_events",
  ]
  [f"_integration-test/test_01_basics.py::{name}" for name in selected]
}

## Population adds the snapshot workload after the same login, cron and source map checks.
export pure application_cases(population: Bool) -> List[Str] {
  let common = ["test_login.py", "test_cron.py", "test_maps.py"]
  if population { [@common, "test_population.py"] } else { common }
}

## Run from the initialized checkout after the backend has verified its endpoint.
export proc application(root: Path, population: Bool) {
  let cases = [fp"{root}/tests/upstream/{file}" for file in application_cases(population)]
  let limit = if population { 900s } else { 600s }
  env ({PYTHONPATH: f"{root}/.work/tmp/tinysentry/_integration-test:{root}/tests/upstream", PYTHONDONTWRITEBYTECODE: "1",
        SENTRY_TEST_HOST: "http://127.0.0.1:9000"}) {
    run --timeout=limit ../pytest-env/bin/pytest -q --tb=no -p conftest -p population_snapshot --noconftest -p no:cacheprovider @cases
  }
}

## The Python pair must coalesce and both controls must form distinct issues.
export pure grouped(groups: List[Str]) -> Bool {
  groups.len() == 4 and groups[0] == groups[1] and set.from(groups).len() == 3
}

## Both normal completion and SIGTERM occur on a successful candidate stop.
export pure stopped(line: Str) -> Bool {
  rx"^[a-z0-9-]+ exited (0|143)$".matches(line)
}

## Match each compact service to a single clean exit, including both worker services.
export proc shutdown(expected: List[Str], rows: List[Str]) {
  var seen = []
  for row in rows {
    let name = row.split(" ")[0]
    guard name in expected and name not in seen and stopped(row) else { fail f"unexpected shutdown: {row}" }
    seen = [@seen, name]
  }
  for name in expected {
    guard name in seen else { fail f"missing shutdown status for {name}" }
  }
}
