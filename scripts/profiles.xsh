##! Public lifecycle actions for dedicated Linux guests.

## Resolve only known actions, without forwarding arbitrary arguments to Buildlib.
export proc targets(argv: List[Str]) -> Result[List[Str], Error] {
  return Ok(["dev-test"]) when argv == ["dev-test"]
  return Ok(["full-init"]) when argv == ["init"]
  return Ok(["full-standard", "up"]) when argv == ["up", "--profile", "standard"]
  return Ok(["compact-up"]) when argv == ["up", "--profile", "compact"]
  return Ok(["stop"]) when argv == ["stop", "--profile", "standard"]
  return Ok(["compact-stop"]) when argv == ["stop", "--profile", "compact"]
  fail "expected init, dev-test, status, logs SERVICE or up/stop --profile standard|compact"
}
