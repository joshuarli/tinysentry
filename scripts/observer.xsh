##! Synthetic benchmark observer events.

## Build a Sentry envelope for a completed benchmark.
export proc envelope(id: Str, duration_ms: Int, offered: Int, accepted: Int, metrics: Map[Int]) -> Result[Str, Error] {
  guard rx"^[0-9a-f]{32}$".matches(id) else { fail "invalid event ID" }
  guard duration_ms >= 0 and offered >= 0 and accepted >= 0 and accepted <= offered else { fail "invalid benchmark counts or duration" }
  let header = json.encode({event_id: id})?
  let item = json.encode({type: "event"})?
  let names = ["stored", "queryable", "drain_ms", "verification_ms", "min_available_kib", "http_p99_us", "lookup_p99_us"]
  guard set.from(metrics.keys()) == set.from(names) else { fail "unexpected observer fields" }
  for {key, value} in metrics {
    guard value >= 0 else { fail "negative measurement" }
    if key in ["stored", "queryable"] {
      guard value == accepted else { fail "incomplete trial" }
    }
  }
  let extra = metrics.set("duration_ms", duration_ms).set("offered", offered).set("accepted", accepted)
  let event = json.encode({event_id: id, level: "info", message: "Synthetic benchmark completed", extra: extra})?
  Ok(f"{header}\n{item}\n{event}\n")
}
