##! Public lifecycle actions for dedicated Linux guests.

## Match the previous generated file exactly when upgrading existing offline guests.
export type CompactConfig = {previous: Str, current: Str}

## Skip both scheduled external requests on the sole compact worker.
export proc compact_config(inline: Str) -> Result[CompactConfig, Error] {
  let marker = "\nSENTRY_AIR_GAP = False\n"
  guard inline.split(marker).len() == 2 else { fail "expected one pinned air-gap setting" }
  let previous = inline.replace(marker, with: "\nSENTRY_AIR_GAP = True\n")
  Ok({previous: previous, current: previous + "SENTRY_BEACON = False\n"})
}

## Relay closes idle HTTP/1 connections after five seconds. Retire nginx's pooled connections first.
export proc compact_nginx(source: Str) -> Result[Str, Error] {
  let relay = "upstream relay {\n\t\tserver relay:3000;\n\t\tkeepalive 2;\n\t}"
  guard source.split(relay).len() == 2 else { fail "expected one pinned Relay upstream" }
  let bounded = relay.replace("keepalive 2;", with: "keepalive 2;\n\t\tkeepalive_timeout 3s;")
  Ok(source.replace(relay, with: bounded))
}

## Return only the local Relay UUID. Credential contents must never appear in errors.
export proc relay_id(credentials: Str) -> Result[Str, Error] {
  let data = json.decode(credentials) ?? null
  let id = json.get(data, ["id"], null).require(Str) ?? ""
  guard rx"^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$".matches(id) else {
    fail "invalid local Relay identity"
  }
  Ok(id)
}

## Resolve only known actions, without forwarding arbitrary arguments to Buildlib.
export proc targets(argv: List[Str]) -> Result[List[Str], Error] {
  return Ok(["dev-test"]) when argv == ["dev-test"]
  return Ok(["dev-trace"]) when argv == ["dev-trace"]
  return Ok(["full-init"]) when argv == ["init"]
  return Ok(["full-standard", "up"]) when argv == ["up", "--profile", "standard"]
  return Ok(["compact-up"]) when argv == ["up", "--profile", "compact"]
  return Ok(["stop"]) when argv == ["stop", "--profile", "standard"]
  return Ok(["compact-stop"]) when argv == ["stop", "--profile", "compact"]
  fail "expected init, identity, dev-test, dev-trace, status, logs SERVICE or up/stop --profile standard|compact"
}
