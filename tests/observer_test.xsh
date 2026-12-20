use observer

const METRICS: Map[Int] = {stored: 98, queryable: 98, drain_ms: 10, verification_ms: 2000,
                           min_available_kib: 1234567, http_p99_us: 3255, lookup_p99_us: 120000}

test synthetic_envelope_contains_completed_benchmark {
  let id = "0123456789abcdef0123456789abcdef"
  let result = observer.envelope(id, 1234, 100, 98, METRICS)?
  assert result.ends_with("\n")
  let lines = result.trim().split("\n")
  assert lines.len() == 3
  let header = json.decode(lines[0])?
  let item = json.decode(lines[1])?
  let event = json.decode(lines[2])?
  assert json.get(header, ["event_id"], "").require(Str)? == id
  assert json.get(item, ["type"], "").require(Str)? == "event"
  assert json.get(event, ["event_id"], "").require(Str)? == id
  assert json.get(event, ["level"], "").require(Str)? == "info"
  assert json.get(event, ["message"], "").require(Str)? == "Synthetic benchmark completed"
  assert json.get(event, ["extra", "duration_ms"], -1).require(Int)? == 1234
  assert json.get(event, ["extra", "offered"], -1).require(Int)? == 100
  assert json.get(event, ["extra", "accepted"], -1).require(Int)? == 98
  assert !("dsn" in result)
  assert !("secret" in result)
}

test rejects_invalid_inputs {
  let id = "0123456789abcdef0123456789abcdef"
  for bad in ["", "0123456789abcdef0123456789abcde", "0123456789ABCDEF0123456789ABCDEF", "g123456789abcdef0123456789abcdef"] {
    assert observer.envelope(bad, 1234, 100, 98, METRICS) is Err(_)
  }
  assert observer.envelope(id, -1, 100, 98, METRICS) is Err(_)
  assert observer.envelope(id, 0, -1, 0, METRICS) is Err(_)
  assert observer.envelope(id, 0, 0, -1, METRICS) is Err(_)
  assert observer.envelope(id, 1234, 97, 98, METRICS) is Err(_)
  assert observer.envelope(id, 0, 0, 0, METRICS.set("stored", 0).set("queryable", 0)) is Ok(_)
  assert observer.envelope(id, 0, 0, 0, {}) is Err(_)
}

test observer_only_accepts_complete_aggregate_metrics {
  let id = "0123456789abcdef0123456789abcdef"
  let metrics: Map[Int] = {stored: 300, queryable: 300, drain_ms: 1412, verification_ms: 48412,
                           min_available_kib: 1234567, http_p99_us: 3255, lookup_p99_us: 120000}
  let result = observer.envelope(id, 30000, 300, 300, metrics)?
  let event = json.decode(result.trim().lines()[2])?
  for {key, value} in metrics {
    assert json.get(event, ["extra", key], null).require(Int)? == value
  }
  assert observer.envelope(id, 30000, 300, 300, metrics.set("identity", 1)) is Err(_)
  assert observer.envelope(id, 30000, 300, 300, metrics.set("queryable", 299)) is Err(_)
  assert observer.envelope(id, 30000, 300, 300, metrics.set("drain_ms", -1)) is Err(_)
}
