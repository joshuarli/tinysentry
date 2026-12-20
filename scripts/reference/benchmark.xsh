use budget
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

proc record_observation(key: Str, identity: Str) {
  let report = json.decode(p".work/tmp/observe.json".read_text()?)?
  let origin = json.get(report, ["origin"], null).require(Str)?
  guard rx"^[a-f0-9]{64}$".matches(origin) and origin != identity else { fail "requires a separate observer" }
  let elapsed = json.get(report, ["duration_ms"], null).require(Int)?
  let offered = json.get(report, ["offered"], null).require(Int)?
  let accepted = json.get(report, ["accepted"], null).require(Int)?
  let id = (run.text openssl rand -hex 16).trim()
  let metrics = json.get(report, ["metrics"], null).require(Map[Int])?
  let body = observer.envelope(id, elapsed, offered, accepted, metrics)?
  guard traffic.post(key, body, time.monotonic()?)?.status == 200 else { fail "observer rejected envelope" }
  verify({id: id, accepted: accepted, offered: offered, duration_ms: elapsed, metrics: metrics}, "test_observer")
  print "observer retrieved the synthetic benchmark event"
}

proc main() {
  guard args.len() == 1 and args[0] in ["traffic", "observe", "sustain"] and p".work/tmp/tinysentry/.initialized".read_text()? == "feature-complete\n" and env.get_or("TINYSENTRY_DISPOSABLE", "")? == "1" else {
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
  let sustain = args == ["sustain"]
  let rate = env.get_or("TINYSENTRY_RPS", if sustain { "10" } else { "1" })? as Int
  let seconds = env.get_or("TINYSENTRY_SECONDS", if sustain { "300" } else { "10" })? as Int
  let seed_value = env.get_or("TINYSENTRY_SEED", "0")? as Int
  let nonce = (run.text openssl rand -hex 16).trim()
  let scenario = env.get_or("TINYSENTRY_SCENARIO", "mixed")?
  guard scenario in ["errors", "mixed"] else { fail "expected mixed or errors" }
  let mixed = scenario == "mixed"
  if sustain {
    guard rate == 10 and seconds == 300 and mixed and seed_value == 0 else { fail "sustain requires the fixed mixed workload" }
    let _ = budget.sample(p"/proc/meminfo".read_lines()?, p"/proc/vmstat".read_lines()?, 8)?
    let cpus = run.text getconf _NPROCESSORS_ONLN
    guard cpus.trim() == "4" else { fail "sustain requires four guest CPUs" }
  }
  let events = traffic.corpus(nonce, seed_value, rate, seconds, mixed)?
  let initial = traffic.sample()?
  guard !sustain or initial.services.len() == 23 else { fail "sustain requires compact execution" }
  let trial = traffic.send(events, rate, key, mixed)?
  let receipts = trial.receipts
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
  let first_at = time.monotonic()?
  let first = traffic.stored(nonce[..16], mixed)?
  var rows = first
  for _ in range(60) {
    break when rows.len() >= events.len()
    time.sleep(1s)
    rows = traffic.stored(nonce[..16], mixed)?
  }
  let drained = time.monotonic()?
  let expected = [f"{event.kind}:{event.id}" for event in events]
  traffic.reconcile(expected, rows)
  let after = traffic.sample()?
  guard initial.services == after.services and initial.oom == after.oom else { fail "service change or guest OOM" }
  let checks = [{kind: event.kind, id: event.id, expected: event.expected} for event in events]
  let lookup = p".work/tmp/readback.json"
  if lookup.exists() { lookup.remove() }
  verify({events: checks}, "test_events")
  let readback = json.decode(lookup.read_text()?)?
  let verified = json.get(readback, ["verified"], null).require(List[Str])?
  traffic.reconcile(expected, verified)
  let lookups = json.get(readback, ["lookup_us"], null).require(List[Int])?
  traffic.reconcile(expected, traffic.stored(nonce[..16], mixed)?)
  let final = traffic.sample()?
  guard initial.services == final.services and initial.oom == final.oom else { fail "service change or guest OOM during readback" }
  let complete = (time.monotonic()? - sent[0]) / 1000000
  let storage_ms = (drained - sent[0]) / 1000000
  let pending = traffic.backlog(events, receipts, first, first_at)?
  let samples = [traffic.backlog(events, receipts, check.rows, check.at)? for check in trial.samples]
  let backlog = [@samples, pending]
  let memory = [check.available for check in trial.samples]
  let available = [initial.available, @memory, after.available, final.available] |> sort |> collect()
  let drain_ms = (drained - finished[-1]) / 1000000
  let usage = traffic.cpu_delta(initial.cpu, after.cpu)?
  var cpu = 0
  for {value} in usage { cpu += value }
  let result = {schema: 2, delivery: delivery, stored: rows.len(), pending_first_poll: events.len() - first.len(),
                backlog: backlog, drain_ms: drain_ms,
                min_sampled_available_kib: available[0],
                queryable: verified.len(), groups: set.from([event.expected.get("group")? for event in events if event.kind == "error"]).len(),
                item_lookups: lookups.len(),
                lookup_us: traffic.distribution(lookups)?,
                through_storage_ms: storage_ms, through_verification_ms: complete,
                stored_milli_rps: rows.len() * 1000000 / storage_ms, verified_milli_rps: checks.len() * 1000000 / complete,
                cpu_us: cpu, cpu_us_per_item: cpu / events.len(), service_cpu_us: usage,
                pss_kib: after.pss, available_kib: after.available, guest_write_bytes: after.written - initial.written}
  print (json.encode(result)?)
  let metrics = {stored: rows.len(), queryable: verified.len(), drain_ms: drain_ms, verification_ms: complete,
                 min_available_kib: available[0], http_p99_us: json.get(delivery, ["http_us", "p99"], null).require(Int)?,
                 lookup_p99_us: json.get(result, ["lookup_us", "p99"], null).require(Int)?}
  if sustain {
    traffic.qualify(backlog, drain_ms, available[0], lookups.len())
  }
  report.write_atomic(json.encode({origin: origin, duration_ms: duration, offered: receipts.len(), accepted: accepted, metrics: metrics})?)
}

main()
