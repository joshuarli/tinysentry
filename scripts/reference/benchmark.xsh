use observer
use profiles
use traffic

proc verify(expected: Record, test: Str) {
  let root = p".".resolve()?
  let ledger = p".work/tmp/expected.json"
  ledger.write_atomic(json.encode(expected)?)
  defer ledger.remove()
  env ({PYTHONPATH: f"{root}/.work/tmp/tinysentry/_integration-test", SENTRY_TEST_HOST: "http://127.0.0.1:9000",
        PYTHONDONTWRITEBYTECODE: "1"}) {
    run --timeout=900s .work/tmp/pytest-env/bin/pytest -q --tb=no --noconftest -p no:cacheprovider f"tests/upstream/test_delivery.py::{test}"
  }
}

proc stored(prefix: Str, mixed: Bool) -> Result[List[Str], Error] {
  guard rx"^[a-f0-9]{16}$".matches(prefix) else { fail "invalid trial prefix" }
  let errors = f"SELECT concat('error:', replaceAll(toString(event_id), '-', '')) FROM errors_local WHERE startsWith(replaceAll(toString(event_id), '-', ''), '{prefix}')"
  let transactions = f"SELECT concat('transaction:', replaceAll(toString(event_id), '-', '')) FROM transactions_local WHERE startsWith(replaceAll(toString(event_id), '-', ''), '{prefix}')"
  let logs = f"SELECT concat('log:', replaceAll(toString(trace_id), '-', '')) FROM eap_items_1_local WHERE item_type = 3 AND startsWith(replaceAll(toString(trace_id), '-', ''), '{prefix}')"
  let query = if mixed { [errors, transactions, logs].join(" UNION ALL ") } else { errors }
  let rows = run.text --timeout=15s docker --host unix:///var/run/docker.sock exec tinysentry-clickhouse-1 clickhouse-client -q $query
  Ok([row for row in rows.lines() if row != ""])
}

proc record_observation(key: Str, identity: Str) {
  let report = json.decode(p".work/tmp/observe.json".read_text()?)?
  let origin = json.get(report, ["origin"], null).require(Str)?
  guard rx"^[a-f0-9]{64}$".matches(origin) and origin != identity else { fail "requires a separate observer" }
  let elapsed = json.get(report, ["duration_ms"], null).require(Int)?
  let offered = json.get(report, ["offered"], null).require(Int)?
  let accepted = json.get(report, ["accepted"], null).require(Int)?
  let id = (run.text openssl rand -hex 16).trim()
  let body = observer.envelope(id, elapsed, offered, accepted)?
  guard traffic.post(key, body, time.monotonic()?)?.status == 200 else { fail "observer rejected envelope" }
  verify({id: id, accepted: accepted, offered: offered, duration_ms: elapsed}, "test_observer")
  print "observer retrieved the synthetic benchmark event"
}

proc main() {
  guard args.len() == 1 and args[0] in ["traffic", "observe"] and p".work/tmp/tinysentry/.initialized".read_text()? == "feature-complete\n" and env.get_or("TINYSENTRY_DISPOSABLE", "")? == "1" else {
    fail "requires a disposable full guest and TINYSENTRY_DISPOSABLE=1"
  }
  let binding = run.text docker --host unix:///var/run/docker.sock port tinysentry-nginx-1 80/tcp
  guard binding.trim() == "127.0.0.1:9000" else { fail "expected the TinySentry loopback proxy" }
  let identity = profiles.relay_id(p".work/tmp/tinysentry/relay/credentials.json".read_text()?)?
  let origin = bytes.from_text(identity).sha256().hex()
  let query = "SELECT public_key FROM sentry_projectkey WHERE project_id = 1"
  let key = (run.text docker --host unix:///var/run/docker.sock exec tinysentry-postgres-1 psql -XAt -U postgres -d postgres -c $query).trim()
  guard rx"^[0-9a-f]{32}$".matches(key) else { fail "expected a single local project key" }
  if args == ["observe"] {
    record_observation(key, origin)
    return
  }
  let report = p".work/tmp/traffic.json"
  if report.exists() { report.remove() }
  let rate = env.get_or("TINYSENTRY_RPS", "1")? as Int
  let seconds = env.get_or("TINYSENTRY_SECONDS", "10")? as Int
  let seed_value = env.get_or("TINYSENTRY_SEED", "0")? as Int
  let nonce = (run.text openssl rand -hex 16).trim()
  let scenario = env.get_or("TINYSENTRY_SCENARIO", "mixed")?
  guard scenario in ["errors", "mixed"] else { fail "expected mixed or errors" }
  let mixed = scenario == "mixed"
  let events = traffic.corpus(nonce, seed_value, rate, seconds, mixed)?
  let initial = traffic.sample()?
  let receipts = traffic.send(events, rate, key)?
  let accepted = [r for r in receipts if r.status == 200].len()
  let late = [r.late_us for r in receipts]
  let ack = [(r.done_ns - r.sent_ns) / 1000 for r in receipts]
  let sent = [r.sent_ns for r in receipts] |> sort |> collect()
  let finished = [r.done_ns for r in receipts] |> sort |> collect()
  let duration = (finished[-1] - sent[0]) / 1000000
  var total_bytes = 0
  for event in events { total_bytes += event.body.byte_len() }
  let delivery = {scenario: scenario, target_rps: rate, seconds: seconds, seed: seed_value, offered: receipts.len(), accepted: accepted,
                  errors: [e for e in events if e.kind == "error"].len(), transactions: [e for e in events if e.kind == "transaction"].len(),
                  logs: [e for e in events if e.kind == "log"].len(),
                  dispatch_span_us: (sent[-1] - sent[0]) / 1000, accepted_per_window_milli_rps: accepted * 1000 / seconds,
                  bytes: total_bytes, items: events.len(), bytes_per_second: total_bytes / seconds,
                  dispatch_lag_us: traffic.distribution(late)?, http_us: traffic.distribution(ack)?,
                  duration_ms: duration}
  print --flush (json.encode(delivery)?)
  guard receipts.len() == events.len() and accepted == events.len() else { fail "incomplete HTTP acceptance" }
  guard [d for d in late if d > 100000].is_empty() else { fail "sender missed schedule by over 100 ms" }
  let first = stored(nonce[..16], mixed)?
  var rows = first
  for _ in range(60) {
    break when rows.len() >= events.len()
    time.sleep(1s)
    rows = stored(nonce[..16], mixed)?
  }
  let drained = time.monotonic()?
  let expected = [f"{event.kind}:{event.id}" for event in events]
  traffic.reconcile(expected, rows)
  let after = traffic.sample()?
  guard initial.services == after.services and initial.oom == after.oom else { fail "service change or guest OOM" }
  let checks = [{kind: event.kind, id: event.id, expected: event.expected} for event in events]
  let lookup = p".work/tmp/lookup-us.json"
  if lookup.exists() { lookup.remove() }
  verify({events: checks}, "test_events")
  let lookups = json.decode(lookup.read_text()?)?.require(List[Int])?
  guard lookups.len() == checks.len() else { fail "incomplete API readback" }
  traffic.reconcile(expected, stored(nonce[..16], mixed)?)
  let complete = (time.monotonic()? - sent[0]) / 1000000
  let storage_ms = (drained - sent[0]) / 1000000
  let result = {schema: 1, delivery: delivery, stored: rows.len(), pending_first_poll: events.len() - first.len(),
                queryable: checks.len(), groups: set.from([event.expected.get("group")? for event in events if event.kind == "error"]).len(),
                lookup_us: traffic.distribution(lookups)?,
                through_storage_ms: storage_ms, through_verification_ms: complete,
                stored_milli_rps: rows.len() * 1000000 / storage_ms, verified_milli_rps: checks.len() * 1000000 / complete,
                cpu_us: after.cpu - initial.cpu, cpu_us_per_item: (after.cpu - initial.cpu) / events.len(),
                pss_kib: after.pss, available_kib: after.available, guest_write_bytes: after.written - initial.written}
  print (json.encode(result)?)
  report.write_atomic(json.encode({origin: origin, duration_ms: duration, offered: receipts.len(), accepted: accepted})?)
}

main()
