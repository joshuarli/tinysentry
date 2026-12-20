##! Synthetic benchmark observer events.

## Build a Sentry envelope for a completed benchmark.
export proc envelope(id: Str, duration_ms: Int, offered: Int, accepted: Int) -> Result[Str, Error] {
  guard rx"^[0-9a-f]{32}$".matches(id) else { fail "invalid event ID" }
  guard duration_ms >= 0 and offered >= 0 and accepted >= 0 and accepted <= offered else { fail "invalid benchmark counts or duration" }
  let header = json.encode({event_id: id})?
  let item = json.encode({type: "event"})?
  let event = json.encode({event_id: id, level: "info", message: "Synthetic benchmark completed", extra: {duration_ms: duration_ms, offered: offered, accepted: accepted}})?
  Ok(f"{header}\n{item}\n{event}\n")
}
