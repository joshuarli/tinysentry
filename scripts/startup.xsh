##! Full-profile experiments shared by the lifecycle and upstream suite.

## Resolve the explicit mode once for lifecycle and integration commands.
export proc parallel() -> Result[Bool, Error] {
  let mode = env.get_or("TINYSENTRY_STARTUP", "default")?
  guard mode in ["default", "parallel"] else { fail "expected default or parallel startup" }
  Ok(mode == "parallel")
}

## The patched CLI is generated only after initialization.
export proc reexec() -> Result[Bool, Error] {
  let mode = env.get_or("TINYSENTRY_SNUBA", "default")?
  guard mode in ["default", "exec"] else { fail "expected default or exec Snuba" }
  Ok(mode == "exec")
}

## The layout requested in the environment. Only initialization can apply it.
export proc replication() -> Result[Bool, Error] {
  let mode = env.get_or("TINYSENTRY_CLICKHOUSE", "default")?
  guard mode in ["default", "replicated"] else { fail "expected default or replicated ClickHouse" }
  Ok(mode == "replicated")
}

## Initialization records the ClickHouse layout, since existing tables cannot change engines.
export proc replicated(root: Path) -> Result[Bool, Error] {
  let requested = replication()?
  let marker = fp"{root}/.clickhouse"
  if !marker.exists() {
    guard !requested else { fail "this instance was initialized with single-node ClickHouse" }
    return false
  }
  guard marker.read_text()? == "replicated\n" else { fail "unexpected ClickHouse layout" }
  Ok(true)
}

## Reject a stale or damaged consumer before Compose mounts it.
export proc check_consumer(file: Path) {
  guard hash.digest_file(file, "sha256")?.hex() == "ef1cc35ba31737193d123bab6ae5ff7c0f580a5624867b52a1eed19403a5900b" else {
    fail "unexpected patched consumer, run make snuba-prepare"
  }
}
