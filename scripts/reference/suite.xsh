use consumers
use parity
use profiles
use receipts
use startup

const PROBES = ["compact-prime", "compact-first", "compact-mixed"]
const COMPACT = ["compact-up", "compact-test", "compact-stop", "compact-parity", "compact-population", @PROBES]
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

type Groups = {sentry: Str, snuba: Str}

proc groups() -> Result[Groups, Error] {
  let project = "label=com.docker.compose.project=tinysentry"
  let sentry = run.text docker ps -q --no-trunc --filter $project --filter "label=tinysentry.prefork=true"
  let snuba = run.text docker ps -q --no-trunc --filter $project --filter "label=tinysentry.snuba=shared"
  Ok({sentry: sentry.trim(), snuba: snuba.trim()})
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
  let snuba_overlay = if reexec { f":{root}/oci/snuba.json" } else { "" }
  let compact = args[0] in COMPACT
  guard !compact or (!reexec and kafka == "default") else { fail "compact mode owns the Snuba and Kafka settings" }
  let small = if compact { f":{root}/oci/compact.yaml" } else { "" }
  let shared = compact or args == ["prefork"] or args == ["prefork-up"]
  let start = args[0] in ["prefork-up", "compact-up"]
  if compact and start {
    let nginx = profiles.compact_nginx(p"nginx.conf".read_text()?)?
    p"nginx-compact.conf".write_atomic(nginx)
    run chmod 644 nginx-compact.conf
  }
  let group = if shared { f":{root}/oci/prefork.yaml" } else { "" }
  let files = f"docker-compose.yml:{root}/oci/errors.json:{root}/oci/full.json{extra}{probes}{snuba_overlay}{group}{small}"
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
    if args == ["compact-stop"] {
      run --timeout=300s docker compose stop --timeout 90
      let profile = json.decode(fp"{root}/reference/compose/feature-complete.json".read_text()?)?
      let expected = consumers.topology(profile, true)?
      let rows = run.text docker compose ps --all --format "{{.Service}} {{.State}} {{.ExitCode}}" @expected
      parity.shutdown(expected, rows.trim().lines())
      return
    }
    if start {
      run --timeout=420s docker compose up --no-build --pull never --wait --wait-timeout 300
      if compact {
        receipts.configure(receipts.database()?, fp"{root}/patches/taskbroker/receipts.sql")
      }
    }
    let active = groups()?
    guard compact == !active.snuba.is_empty() and shared == !active.sentry.is_empty() else {
      fail "suite does not match running consumer mode"
    }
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
    } else if args[0] in ["compact-population", "standard-population"] {
      guard env.get_or("TINYSENTRY_DISPOSABLE", "")? == "1" else { fail "set TINYSENTRY_DISPOSABLE=1 on an isolated guest" }
      let binding = run.text docker port tinysentry-nginx-1 80/tcp
      guard binding.trim() == "127.0.0.1:9000" else { fail "expected the TinySentry loopback proxy" }
      let result = p"population.json"
      let snapshot = fp"../{args[0]}.json"
      if snapshot.exists() { snapshot.remove() }
      if result.exists() { result.remove() }
      env ({PYTHONPATH: f"{root}/.work/tmp/tinysentry/_integration-test:{root}/tests/upstream", PYTHONDONTWRITEBYTECODE: "1"}) {
        let population = [fp"{root}/tests/upstream/{file}" for file in ["test_login.py", "test_cron.py", "test_maps.py", "test_population.py"]]
        run --timeout=900s ../pytest-env/bin/pytest -q --tb=no -p conftest -p population_snapshot --noconftest -p no:cacheprovider @population
      }
      result.rename(to: snapshot)
    } else if args == ["compact-parity"] {
      let offline = fp"{root}/tests/fixtures/offline_worker.py".read_text()?
      run --timeout=120s docker compose exec -T taskworker python -B -c $offline
      env ({PYTHONPATH: f"{root}/.work/tmp/tinysentry/_integration-test:{root}/tests/upstream", PYTHONDONTWRITEBYTECODE: "1"}) {
        let parity_cases = [fp"{root}/tests/upstream/{file}" for file in ["test_login.py", "test_cron.py", "test_maps.py"]]
        run --timeout=600s ../pytest-env/bin/pytest -q --tb=no -p conftest -p population_snapshot --noconftest -p no:cacheprovider @parity_cases
      }
    } else if args[0] in PROBES {
      let fixture = p"_integration-test/test_compact.py"
      guard !fixture.exists() else { fail "fixture path already in use" }
      fixture.write(fp"{root}/tests/upstream/test_compact.py".read_text()?)
      defer fixture.remove()
      let cases_by_action: Map[Str] = {"compact-prime": "test_prepared_login", "compact-first": "test_first_issue", "compact-mixed": "test_mixed"}
      let test_name = cases_by_action.get(args[0])?
      let options = if args[0] == "compact-first" { ["--noconftest"] } else { [] }
      run --timeout=600s ../pytest-env/bin/pytest -q --tb=no @options f"{fixture}::{test_name}"
    } else if !start {
      run --timeout=1200s ../pytest-env/bin/pytest -q --tb=no @cases
    }
    if shared {
      cd (root) {
        let mode = if compact { "compact" } else { "prefork" }
        let _ = run.text sh scripts/xsh/run scripts/reference/memory.xsh tinysentry $mode
      }
    }
    guard active == groups()? else { fail "consumer mode changed during tests" }
  }
}

proc main() {
  let base = p".".resolve()?
  cd (p".work/tmp/tinysentry") {
    if args == ["setup"] {
      setup()
    } else if args.len() == 1 and args[0] in COMPACT {
      env ({TINYSENTRY_STARTUP: "parallel", SENTRY_TASKWORKER_CONCURRENCY: "1", LAUNCHPAD_TASKWORKER_CONCURRENCY: "1"}) {
        suite(base)
      }
    } else if args.len() == 1 and args[0] in ["test", "workers", "prefork", "prefork-up", "standard-population"] {
      suite(base)
    } else {
      fail "unknown suite action"
    }
  }?
}

main()
