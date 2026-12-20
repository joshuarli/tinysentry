use traffic

const NONCE = "abcd1234abcd1234abcd1234abcd1234"

test service_cpu_is_independent_of_order_and_rejects_resets {
  let before: Map[Int] = {web: 500, relay: 10}
  let after: Map[Int] = {relay: 23, web: 540}
  let expected: Map[Int] = {web: 40, relay: 13}
  assert traffic.cpu_delta(before, after)? == expected
  assert traffic.cpu_delta(before, after.set("web", 499)) is Err(_)
  assert traffic.cpu_delta(before, after.set("worker", 0)) is Err(_)
  assert traffic.cpu_delta(before, {web: 510, worker: 10}) is Err(_)
}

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

test backlog_counts_only_acknowledged_items_by_family {
  let events = traffic.corpus(NONCE, 0, 1, 3, true)?
  let receipts = [
    {sent_ns: 0, done_ns: 1000, late_us: 0, status: 200},
    {sent_ns: 1000000000, done_ns: 1000001000, late_us: 0, status: 200},
    {sent_ns: 2000000000, done_ns: 2000001000, late_us: 0, status: 200},
  ]
  let stored = [f"error:{events[0].id}"]
  let check = traffic.backlog(events, receipts, stored, 2000000000)?
  assert json.get(check, ["accepted"], null).require(Int)? == 2
  assert json.get(check, ["pending", "transaction"], null).require(Int)? == 1
  assert json.get(check, ["pending", "log"], null).require(Int)? == 0
  assert json.get(check, ["pending", "error"], null).require(Int)? == 0
  assert traffic.backlog(events, receipts, [@stored, @stored], 3000000000) is Err(_)
  assert traffic.backlog(events, [], [], 3000000000) is Err(_)
}

test sustained_gate_rejects_pressure_and_missing_checks {
  let edge = {error: 40, transaction: 30, log: 30}
  let samples: List[Record] = [{elapsed_ms: (i + 1) * 10000, pending: edge} for i in range(30)]
  traffic.qualify(samples, 10000, 524288, 1080, 10)
  assert traffic.qualify(samples, 10001, 524288, 1080, 10) is Err(_)
  assert traffic.qualify(samples, 9999, 524287, 1080, 10) is Err(_)
  assert traffic.qualify(samples, 9999, 524288, 1079, 10) is Err(_)
  assert traffic.qualify(samples[1..], 9999, 524288, 1080, 10) is Err(_)
  let late: Record = {elapsed_ms: 301001, pending: edge}
  assert traffic.qualify([@samples[..29], late], 9999, 524288, 1080, 10) is Err(_)
  let spike: Record = {elapsed_ms: 300000, pending: {error: 40, transaction: 31, log: 30}}
  assert traffic.qualify([@samples[..29], spike], 9999, 524288, 1080, 10) is Err(_)
  traffic.qualify([@samples[..29], spike], 9999, 524288, 10800, 100)
  assert traffic.qualify(samples, 9999, 524288, 1080, 100) is Err(_)
  let overload: Record = {elapsed_ms: 300000, pending: {error: 500, transaction: 300, log: 201}}
  assert traffic.qualify([@samples[..29], overload], 9000, 524288, 10800, 100) is Err(_)
}

test capacity_requires_the_fixed_sustained_scenario {
  for rate in [20, 30, 50, 100] {
    traffic.capacity_probe(rate * 20, rate * 10 - 16, 524288, rate)
    assert traffic.capacity_probe(rate * 20, rate * 10 - 17, 524288, rate) is Err(_)
    assert traffic.capacity_probe(rate * 20, rate * 10, 524287, rate) is Err(_)
    assert traffic.corpus(NONCE, 0, rate, 3, true)?.len() == rate * 3
  }
  assert traffic.corpus(NONCE, 0, 100, 300, true) is Err(_)
  assert traffic.corpus(NONCE, 1, 100, 300, true, true) is Err(_)
  assert traffic.corpus(NONCE, 0, 100, 299, true, true) is Err(_)
  assert traffic.corpus(NONCE, 0, 100, 300, false, true) is Err(_)
  assert traffic.corpus(NONCE, 0, 500, 300, true, true) is Err(_)
}

test capacity_trial_has_ten_thousand_complete_triples {
  let events = traffic.corpus(NONCE, 0, 100, 300, true, true)?
  assert events.len() == 30000
  assert set.from([e.id for e in events]).len() == 30000
  assert set.from([e.expected.get("group")? for e in events if e.kind == "error"]).len() == 2503
  for i in range(10000) {
    let base = i * 3
    assert events[base].kind == "error"
    assert events[base + 1].kind == "transaction"
    assert events[base + 2].kind == "log"
    assert events[base + 1].expected.get("trace")? == events[base + 2].id
  }
}

test unassigned_taskworker_fails_even_with_zero_lag {
  let pairs = ["ingest-consumer ingest-events", "ingest-consumer ingest-transactions", "ingest-occurrences ingest-occurrences",
               "snuba-consumers events", "transactions_group transactions", "eap_items_group snuba-items"]
  let header = "GROUP             TOPIC           PARTITION  CURRENT-OFFSET  LOG-END-OFFSET  LAG             CONSUMER-ID                                  HOST            CLIENT-ID\n"
  let rows = header + [f"{pair}  0  42 42 0 client host id" for pair in pairs].join("\n")
  let worker = "\ntaskworker  taskworker  0 13 13 0 active host id"
  let healthy = traffic.check_assignments(rows + worker)?
  let stalled = "taskworker      taskworker      0          48983           49267           284             -               -               -"
  let snapshot = rows + "\n\n" + header + stalled
  assert traffic.check_assignments(snapshot) is Err(_)
  assert traffic.check_assignments(rows + worker, true) is Err(_)
  assert traffic.check_assignments(snapshot.replace("284", with: "285"), true) is Err(_)
  let missing = traffic.check_assignments(snapshot, true)?
  assert missing.worker.lag == 284
  assert traffic.recovered(missing.worker, healthy.worker) is Err(_)
  assert traffic.recovered(healthy.worker, healthy.worker) is Err(_)
  traffic.recovered(missing.worker, {committed: 49267, end: 49269, lag: 2})
  let next = traffic.check_assignments(rows.replace("42 42", with: "82 82") + worker)?
  assert traffic.volume(next, healthy) is Err(_)
  let counts = traffic.volume(healthy, next)?
  traffic.exactly(counts, 40)
  assert traffic.exactly({}, 40) is Err(_)
  for topic in ["ingest-events", "events", "ingest-transactions", "transactions"] {
    assert counts.get(topic)? == 40
    assert traffic.exactly(counts.set(topic, 41), 40) is Err(_)
    assert traffic.exactly(counts.set(topic, 39), 40) is Err(_)
  }
  assert traffic.check_assignments(rows.replace("CONSUMER-ID", with: "OWNER") + worker) is Err(_)
  assert traffic.check_assignments(rows + worker + " unexpected") is Err(_)
  assert traffic.check_assignments(rows.replace(header, with: "") + worker) is Err(_)
  assert traffic.check_assignments(rows) is Err(_)
  assert traffic.check_assignments(rows + worker + worker) is Err(_)
  assert traffic.check_assignments(rows + worker.replace("active host id", with: "- - -")) is Err(_)
}

test require_traffic_during_fault_and_after_confirmed_resume {
  let outage = traffic.Interruption(paused_ns: 20, sampled_ns: 60, resumed_ns: 75,
                                       offsets: {committed: 10, end: 12, lag: 2})
  let early = traffic.Receipt(sent_ns: 1, done_ns: 10, late_us: 0, status: 200)
  let frozen = traffic.Receipt(sent_ns: 30, done_ns: 40, late_us: 0, status: 200)
  let late = traffic.Receipt(sent_ns: 80, done_ns: 90, late_us: 0, status: 200)
  let uncertain = traffic.Receipt(sent_ns: 70, done_ns: 85, late_us: 0, status: 200)
  let _ = traffic.overlap([early, frozen, late], outage)?
  assert traffic.overlap([early, frozen, uncertain], outage) is Err(_)
  assert traffic.overlap([early, uncertain, late], outage) is Err(_)
  assert traffic.overlap([frozen, late], outage) is Err(_)
}
