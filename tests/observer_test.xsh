use observer

test synthetic_envelope_contains_completed_benchmark {
  let id = "0123456789abcdef0123456789abcdef"
  let result = observer.envelope(id, 1234, 100, 98)?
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
    assert observer.envelope(bad, 0, 0, 0) is Err(_)
  }
  assert observer.envelope(id, -1, 0, 0) is Err(_)
  assert observer.envelope(id, 0, -1, 0) is Err(_)
  assert observer.envelope(id, 0, 0, -1) is Err(_)
  assert observer.envelope(id, 0, 1, 2) is Err(_)
  assert observer.envelope(id, 0, 0, 0) is Ok(_)
}
