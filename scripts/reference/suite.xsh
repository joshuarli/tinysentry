use startup

const BASE = "http://127.0.0.1:9000"

proc setup() {
  run uv export --frozen --no-emit-project --no-header --no-annotate --output-file ../upstream-requirements.txt --quiet
  run uv venv --allow-existing --python 3.12 ../pytest-env
  run uv pip sync --python ../pytest-env/bin/python --require-hashes --only-binary ":all:" --default-index "https://pypi.org/simple" ../upstream-requirements.txt
  run cp ../../../tests/upstream/pnpm-lock.yaml _integration-test/nodejs/pnpm-lock.yaml
  run pnpm --dir _integration-test/nodejs install --frozen-lockfile --ignore-scripts
}

proc peers() -> Result[List[Str], Error] {
  let rows = run.text docker compose ps --format "{{.Service}} {{.ID}}"
  let ids = [row for row in rows.trim().lines() if !row.starts_with("taskworker ")]
  guard ids.len() == 52 else { fail "expected all other full-profile services" }
  Ok(ids)
}

proc worker_sample(root: Path, pair: Int, workers: Int) {
  env ({SENTRY_TASKWORKER_CONCURRENCY: f"{workers}"}) {
    run --timeout=180s docker compose up --no-deps --force-recreate --no-build --pull never --wait --wait-timeout 145 taskworker
  }
  let command = run.text docker inspect --format "{{json .Config.Cmd}}" tinysentry-taskworker-1
  guard f"--concurrency={workers}" in json.decode(command)?.require(List[Str])? else { fail "wrong concurrency" }
  time.sleep(8s)
  let snapshot = run.text sh fp"{root}/scripts/xsh/run" fp"{root}/scripts/reference/memory.xsh" tinysentry
  let data = json.decode(snapshot)?
  let services = json.get(data, ["services"], []).require(List[Record])?
  guard services.len() == 53 else { fail "incomplete stack" }
  for service in services {
    if json.get(service, ["service"], "").require(Str)? == "taskworker" {
      let pss = json.get(service, ["pss_kib"], null).require(Int)?
      let programs = json.get(service, ["programs"], []).require(List[Record])?
      let total = json.get(data, ["pss_kib"], null).require(Int)?
      print --flush (json.encode({pair: pair, workers: workers, processes: programs.len(), pss_kib: pss, total_pss_kib: total})?)
      return
    }
  }
  fail "taskworker missing"
}

proc suite(root: Path) {
  guard p".initialized".read_text()? == "feature-complete\n" else { fail "requires full-init" }
  guard p".env.custom".read_text()? == "COMPOSE_PROFILES=feature-complete\nSENTRY_BIND=127.0.0.1:9000\n" else {
    fail "unexpected profile or bind address"
  }
  let kafka = env.get_or("TINYSENTRY_KAFKA", "default")?
  guard kafka in ["default", "small"] else { fail "unexpected Kafka configuration" }
  let extra = if kafka == "small" { f":{root}/oci/kafka.json" } else { "" }
  let probes = if startup.parallel() { f":{root}/oci/startup.json" } else { "" }
  let reexec = startup.reexec()?
  if reexec {
    startup.check_consumer(p"rust_consumer.py")
  }
  let consumers = if reexec { f":{root}/oci/snuba.json" } else { "" }
  let shared = args == ["prefork"] or args == ["prefork-up"]
  let group = if shared { f":{root}/oci/prefork.yaml" } else { "" }
  let files = f"docker-compose.yml:{root}/oci/errors.json:{root}/oci/full.json{extra}{probes}{consumers}{group}"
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
    if args == ["prefork-up"] {
      run --timeout=420s docker compose up --no-build --pull never --wait --wait-timeout 300
    }
    let active = run.text docker ps -q --filter "label=com.docker.compose.project=tinysentry" --filter "label=tinysentry.prefork=true"
    guard shared == !active.trim().is_empty() else { fail "suite does not match running consumer mode" }
    if args == ["workers"] {
      guard kafka == "default" else { fail "use the default broker for the worker experiment" }
      let heap = run.text docker compose exec -T kafka jcmd 1 VM.flags
      guard "-XX:MaxHeapSize=1073741824" in heap else { fail "restore the default Kafka heap first" }
      let initial = peers()?
      for pair in range(5) {
        let order = if pair % 2 == 0 { [4, 1] } else { [1, 4] }
        for workers in order {
          worker_sample(root, pair, workers)
          let current = peers()?
          guard set.from(current) == set.from(initial) else { fail "peer containers changed during measurement" }
        }
      }
    } else if args != ["prefork-up"] {
      run --timeout=1200s ../pytest-env/bin/pytest -q --tb=no @cases
    }
    if shared {
      cd (root) {
        let _ = run.text sh scripts/xsh/run scripts/reference/memory.xsh tinysentry prefork
      }
    }
    let current = run.text docker ps -q --filter "label=com.docker.compose.project=tinysentry" --filter "label=tinysentry.prefork=true"
    guard active == current else { fail "consumer mode changed during tests" }
  }
}

proc main() {
  let base = p".".resolve()?
  cd (p".work/tmp/tinysentry") {
    if args == ["setup"] {
      setup()
    } else if args.len() == 1 and args[0] in ["test", "workers", "prefork", "prefork-up"] {
      suite(base)
    } else {
      fail "expected setup, test, prefork, prefork-up or workers"
    }
  }?
}

main()
