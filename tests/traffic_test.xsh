use traffic

const NONCE = "abcd1234abcd1234abcd1234abcd1234"

test reproducible_envelopes_and_separate_runs {
  let events = traffic.corpus(NONCE, 0, 10, 1)?
  assert events == traffic.corpus(NONCE, 0, 10, 1)?
  assert events.len() == 10
  assert events[0].expected == events[4].expected
  assert events[3].expected != events[7].expected
  assert events[2].body.byte_len() > 2000
  assert events[0].body != traffic.corpus(NONCE, 1, 10, 1)?[0].body
  let other = traffic.corpus("eeee1234abcd1234abcd1234abcd1234", 4, 10, 1)?
  assert events[0].id != other[0].id
  assert set.from([event.id for event in events]).len() == 10
  for event in events {
    let lines = event.body.trim().lines()
    assert lines.len() == 3
    assert json.get(json.decode(lines[0])?, ["event_id"], "").require(Str)? == event.id
    assert json.get(json.decode(lines[1])?, ["type"], "").require(Str)? == "event"
    let data = json.decode(lines[2])?
    assert json.get(data, ["event_id"], "").require(Str)? == event.id
    assert json.get(data, ["exception", "values", 0, "value"], "").require(Str)? == event.expected.get("message")?
  }
}

test unsafe_or_unbounded_trials_fail {
  assert traffic.corpus(NONCE, 0, 5000, 2) is Err(_)
  assert traffic.corpus(NONCE, 0, 0, 1) is Err(_)
  assert traffic.corpus(NONCE, 0, 1, -1) is Err(_)
  assert traffic.corpus("not-an-id", 0, 1, 1) is Err(_)
  assert traffic.post("", "bad", 0) is Err(_)
}

test identity_reconciliation_and_quantiles {
  traffic.reconcile(["a", "b"], ["b", "a"])
  assert traffic.reconcile(["a", "b"], ["a", "a"]) is Err(_)
  assert traffic.reconcile(["a", "b"], ["a", "c"]) is Err(_)
  assert traffic.reconcile(["a"], ["a", "a"]) is Err(_)
  assert traffic.reconcile([], []) is Err(_)
  assert traffic.distribution([]) is Err(_)
  let stats = traffic.distribution([100 - i for i in range(100)])?
  assert stats == {p50: 50, p95: 95, p99: 99, max: 100}
}

test mixed_replay_links_each_log_to_its_captured_span {
  let events = traffic.corpus(NONCE, 0, 10, 1, true)?
  assert events.len() == 10
  for offset in [0, 3, 6] {
    assert events[offset].kind == "error"
    let transaction = events[offset + 1]
    let log = events[offset + 2]
    assert transaction.kind == "transaction"
    assert log.kind == "log"
    let tx = json.decode(transaction.body.trim().lines()[2])?
    let data = json.decode(log.body.trim().lines()[2])?
    let trace = json.get(tx, ["contexts", "trace", "trace_id"], null).require(Str)?
    assert trace == log.id
    assert json.get(data, ["items", 0, "trace_id"], null).require(Str)? == trace
    assert json.get(data, ["items", 0, "span_id"], null).require(Str)? == transaction.expected.get("child")?
    assert json.get(tx, ["spans", 0, "parent_span_id"], null).require(Str)? == transaction.expected.get("parent")?
    assert json.get(data, ["items", 0, "body"], null).require(Str)? == log.expected.get("message")?
  }
  assert traffic.corpus(NONCE, 0, 1, 1, true) is Err(_)
}
