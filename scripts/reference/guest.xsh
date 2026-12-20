##! Exercise the full profile on a dedicated swap-free Linux VM.
use budget
use consumers
use parity

proc snapshot(gib: Int) -> Result[budget.Sample, Error] {
  budget.sample(p"/proc/meminfo".read_lines()?, p"/proc/vmstat".read_lines()?, gib)
}

proc services(compact: Bool) -> Result[List[Str], Error] {
  let socket = ["--host", "unix:///var/run/docker.sock"]
  let selection = if compact { "-q" } else { "-aq" }
  let output = run.text docker @socket ps $selection --no-trunc --filter "label=com.docker.compose.project=tinysentry"
  let ids = output.trim().lines()
  let profile = json.decode(p"reference/compose/feature-complete.json".read_text()?)?
  let full = json.get(profile, ["services"], {}).require(Record)?
  let expected = if compact { consumers.topology(profile, true)? } else { full.keys() }
  guard ids.len() == expected.len() and full.keys().len() == 53 else { fail "incomplete full profile" }
  let format = "{{index .Config.Labels \"com.docker.compose.service\"}} {{.Id}} {{.State.Status}} {{.State.OOMKilled}} {{.RestartCount}} {{with index .State \"Health\"}}{{.Status}}{{else}}none{{end}}"
  let rows = (run.text docker @socket inspect --format $format @ids).trim().lines()
  let names = collect {
    for row in rows {
      let name = row.split(" ")[0]
      let probe = json.get(profile, ["services", name, "healthcheck", "test"], []).require(List[Str])?
      guard budget.ready(row, !probe.is_empty()) else { fail f"service failed qualification: {row}" }
      yield name
    }
  }
  guard rows.len() == expected.len() and set.from(names) == set.from(expected) else { fail "unexpected service set" }
  Ok(rows)
}

proc events() -> Result[List[Str], Error] {
  let query = "SELECT event_id, group_id FROM errors_local ORDER BY event_id"
  let data = run.text docker --host "unix:///var/run/docker.sock" exec tinysentry-clickhouse-1 clickhouse-client -q $query
  let rows = data.trim().lines()
  let ids = [row.split("\t")[0] for row in rows]
  guard rows.len() >= 40 and set.from(ids).len() == rows.len() else { fail "missing or duplicate error rows" }
  Ok(rows)
}

proc workload(initial: budget.Sample, first: List[Str], phase: Str) {
  run --timeout=1300s sh scripts/xsh/run scripts/reference/suite.xsh compact-test
  run --timeout=1200s sh scripts/xsh/run scripts/reference/runtime.xsh errors backlog
  for _ in range(90) {
    let health = run.text docker --host "unix:///var/run/docker.sock" inspect --format "{{.State.Health.Status}}" tinysentry-taskworker-1
    break when health.trim() == "healthy"
    time.sleep(1s)
  }
  guard set.from(services(true)?) == set.from(first) else { fail "service changed under load" }
  let after = snapshot(8)?
  guard budget.stable(initial, after) else { fail "guest memory changed or OOM during workload" }
  let memory = run.text sh scripts/xsh/run scripts/reference/memory.xsh tinysentry compact
  let pss = json.get(json.decode(memory)?, ["pss_kib"], null).require(Int)?
  print --flush (json.encode({phase: phase, available_kib: after.available_kib, pss_kib: pss})?)
}

proc cycle(initial: budget.Sample, first: List[Str]) {
  workload(initial, first, "before_restart")
  let saved = events()?
  run --timeout=360s sh scripts/xsh/run scripts/reference/suite.xsh compact-stop
  let ids = [row.split(" ")[1] for row in first]
  let format = "{{index .Config.Labels \"com.docker.compose.service\"}} {{.State.Status}} {{.State.ExitCode}}"
  let stopped = run.text docker --host "unix:///var/run/docker.sock" inspect --format $format @ids
  for row in stopped.trim().lines() {
    guard parity.stopped(row) else { fail f"unexpected shutdown: {row}" }
  }
  run --timeout=480s sh scripts/xsh/run scripts/reference/suite.xsh compact-up
  guard set.from(services(true)?) == set.from(first) else { fail "service replaced during restart" }
  guard events()? == saved else { fail "stored events or issue assignments changed" }
  print --flush f"retained {saved.len()} error rows across restart"
  workload(initial, first, "after_restart")
  guard events()?.len() >= saved.len() + 40 else { fail "missing new events after restart" }
}

proc main() {
  if args == ["compact-prime"] or args == ["compact-first"] or args == ["compact-mixed"] or args == ["compact-parity"] {
    let initial = snapshot(8)?
    let first = services(true)?
    let started = time.now()
    if args == ["compact-prime"] {
      let count = run.text docker --host "unix:///var/run/docker.sock" exec tinysentry-clickhouse-1 clickhouse-client -q "SELECT count() FROM errors_local"
      guard count.trim() == "0" else { fail "prime requires a fresh guest without errors" }
    }
    run --timeout=660s sh scripts/xsh/run scripts/reference/suite.xsh @args
    guard set.from(services(true)?) == set.from(first) else { fail "service changed under load" }
    let end = snapshot(8)?
    guard budget.stable(initial, end) else { fail "guest memory changed or OOM during workload" }
    print (json.encode({workload: args[0], elapsed_ms: time.now() - started,
      available_kib: end.available_kib, services: first.len(), oom_kills: end.oom_kills - initial.oom_kills})?)
    return
  }
  let compact = args == ["compact"]
  guard compact or args.is_empty() else { fail "unexpected guest mode" }
  let limit = if compact { "8" } else { e"TINYSENTRY_GUEST_GIB"? }
  guard limit in ["8", "12"] else { fail "set TINYSENTRY_GUEST_GIB to 8 or 12" }
  let gib = limit as Int
  guard p".work/tmp/tinysentry/.initialized".read_text()? == "feature-complete\n" else { fail "requires full profile" }
  let live = run.text docker --host "unix:///var/run/docker.sock" ps -q --filter "label=com.docker.compose.project=tinysentry"
  guard live.trim().is_empty() else { fail "stop the instance before qualification" }
  let initial = snapshot(gib)?
  let started = time.now()
  if compact {
    run --timeout=480s sh scripts/xsh/run scripts/reference/suite.xsh compact-up
  } else {
    run --timeout=480s sh scripts/xsh/run scripts/reference/runtime.xsh errors up
  }
  let first = services(compact)?
  let ready = time.now()
  let warm = snapshot(gib)?
  guard budget.stable(initial, warm) else { fail "guest memory changed or OOM occurred during startup" }
  if compact {
    cycle(initial, first)
  } else {
    run --timeout=1200s sh scripts/xsh/run scripts/reference/runtime.xsh errors qualify
  }
  let last = services(compact)?
  guard set.from(first) == set.from(last) else { fail "service replaced across restart" }
  let end = snapshot(gib)?
  guard budget.stable(initial, end) else { fail "guest memory changed or OOM occurred during qualification" }
  print (json.encode({budget_gib: gib, total_kib: end.total_kib, ready_available_kib: warm.available_kib,
    final_available_kib: end.available_kib, startup_ms: ready - started, total_ms: time.now() - started,
    services: last.len(), oom_kills: end.oom_kills - initial.oom_kills})?)
}

main()
