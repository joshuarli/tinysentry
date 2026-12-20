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
