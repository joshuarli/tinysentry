##! Preserve each pinned Sentry CLI invocation with a private heartbeat.

## Return consumer arguments keyed by the upstream Compose service.
export proc commands(profile: Any) -> Result[Map[List[Str]], Error] {
  var result: Map[List[Str]] = {}
  let services = json.get(profile, ["services"], {}).require(Map[Any])?
  for {key, value} in services {
    let raw = json.get(value, ["command"], null)
    continue when raw == null
    let argv = raw.require(List[Str])?
    continue when argv.len() < 2 or argv[0] != "run" or argv[1] != "consumer"
    guard rx"^[a-z0-9-]+$".matches(key) and argv.len() > 2 and
          "--consumer-group" in argv and "--healthcheck-file-path" in argv and
          "/tmp/health.txt" in argv else { fail "unexpected consumer command" }
    let args = [if arg == "/tmp/health.txt" { f"/tmp/{key}.health" } else { arg } for arg in argv[2..]]
    result = result.set(key, args)
  }
  guard result.len() == 14 else { fail "expected fourteen Sentry consumer commands" }
  Ok(result)
}

## Return all background Snuba commands with independent heartbeat paths.
export proc snuba(profile: Any) -> Result[Map[List[Str]], Error] {
  var result: Map[List[Str]] = {}
  let services = json.get(profile, ["services"], {}).require(Map[Any])?
  for {key, value} in services {
    continue unless key.starts_with("snuba-") and key != "snuba-api"
    let argv = json.get(value, ["command"], []).require(List[Str])?
    guard rx"^snuba-[a-z0-9-]+$".matches(key) and !argv.is_empty() and
      argv[0] in ["rust-consumer", "accepted-outcomes-consumer", "replacer", "subscriptions-scheduler-executor"] else {
      fail f"unexpected Snuba service {key}"
    }
    let heartbeat = f"/tmp/{key}.health"
    if key == "snuba-outcomes-accepted-consumer" {
      guard "--health-check-file" not in argv else { fail "unexpected outcomes probe" }
      result = result.set(key, [@argv, "--health-check-file", heartbeat])
    } else {
      guard "--health-check-file" in argv and "/tmp/health.txt" in argv else { fail f"missing probe for {key}" }
      result = result.set(key, [if arg == "/tmp/health.txt" { heartbeat } else { arg } for arg in argv])
    }
  }
  guard result.len() == 18 else { fail "expected eighteen Snuba commands" }
  Ok(result)
}

## Expected Compose names when shared processes host the pinned pipelines.
export proc topology(profile: Any, compact: Bool) -> Result[List[Str], Error] {
  let original = json.get(profile, ["services"], {}).require(Record)?
  let sentry = commands(profile)?
  let background = snuba(profile)?
  let independent = [key for key in original.keys() if key not in sentry and (!compact or key not in background)]
  let grouped = if compact { ["events-consumer", "snuba-errors-consumer"] } else { ["events-consumer"] }
  Ok([@independent, @grouped])
}

## Compose keeps the original services available under the independent profile.
export proc exclusions(profile: Any, compact: Bool) -> Result[Str, Error] {
  let original = json.get(profile, ["services"], null).require(Record)?
  let active = topology(profile, compact)?
  let disabled = [key for key in original.keys() if key not in active] |> sort
  let entries = [f"  {key}:\n    profiles: !override [independent]\n" for key in disabled]
  Ok("services:\n" + entries.join(""))
}
