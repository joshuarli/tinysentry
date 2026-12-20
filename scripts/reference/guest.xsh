##! Exercise a stopped full profile on a dedicated swap-free Linux VM.
use budget

proc snapshot(gib: Int) -> Result[budget.Sample, Error] {
  budget.sample(p"/proc/meminfo".read_lines()?, p"/proc/vmstat".read_lines()?, gib)
}

proc services() -> Result[List[Str], Error] {
  let socket = ["--host", "unix:///var/run/docker.sock"]
  let output = run.text docker @socket ps -aq --no-trunc --filter "label=com.docker.compose.project=tinysentry"
  let ids = output.trim().lines()
  guard ids.len() == 53 else { fail "expected all 53 containers" }
  let format = "{{index .Config.Labels \"com.docker.compose.service\"}} {{.Id}} {{.State.Status}} {{.State.OOMKilled}} {{.RestartCount}} {{with index .State \"Health\"}}{{.Status}}{{else}}none{{end}}"
  let rows = (run.text docker @socket inspect --format $format @ids).trim().lines()
  let profile = json.decode(p"reference/compose/feature-complete.json".read_text()?)?
  let expected = json.get(profile, ["services"], {}).require(Record)?
  let names = collect {
    for row in rows {
      let name = row.split(" ")[0]
      let probe = json.get(profile, ["services", name, "healthcheck", "test"], []).require(List[Str])?
      guard budget.ready(row, !probe.is_empty()) else { fail f"service failed qualification: {row}" }
      yield name
    }
  }
  guard rows.len() == 53 and set.from(names) == set.from(expected.keys()) else { fail "unexpected service set" }
  Ok(rows)
}

proc main() {
  let limit = e"TINYSENTRY_GUEST_GIB"?
  guard limit in ["8", "12"] else { fail "set TINYSENTRY_GUEST_GIB to 8 or 12" }
  let gib = limit as Int
  guard p".work/tmp/tinysentry/.initialized".read_text()? == "feature-complete\n" else { fail "requires full profile" }
  let live = run.text docker --host "unix:///var/run/docker.sock" ps -q --filter "label=com.docker.compose.project=tinysentry"
  guard live.trim().is_empty() else { fail "stop the instance before qualification" }
  let initial = snapshot(gib)?
  let started = time.now()
  run --timeout=480s sh scripts/xsh/run scripts/reference/runtime.xsh errors up
  let first = services()?
  let ready = time.now()
  let warm = snapshot(gib)?
  guard budget.stable(initial, warm) else { fail "guest memory changed or OOM occurred during startup" }
  run --timeout=1200s sh scripts/xsh/run scripts/reference/runtime.xsh errors qualify
  let last = services()?
  guard set.from(first) == set.from(last) else { fail "service replaced across restart" }
  let end = snapshot(gib)?
  guard budget.stable(initial, end) else { fail "guest memory changed or OOM occurred during qualification" }
  print (json.encode({budget_gib: gib, total_kib: end.total_kib, ready_available_kib: warm.available_kib,
    final_available_kib: end.available_kib, startup_ms: ready - started, total_ms: time.now() - started,
    services: last.len(), oom_kills: end.oom_kills - initial.oom_kills})?)
}

main()
