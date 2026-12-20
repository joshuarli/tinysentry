use budget
use observer
use profiles
use receipts as broker
use traffic

proc verify(expected: Record, test: Str) {
  let root = p".".resolve()?
  let ledger = p".work/tmp/expected.json"
  ledger.write_atomic(json.encode(expected)?)
  defer ledger.remove()
  env ({PYTHONPATH: f"{root}/.work/tmp/tinysentry/_integration-test", SENTRY_TEST_HOST: "http://127.0.0.1:9000",
        PYTHONDONTWRITEBYTECODE: "1"}) {
    run --timeout=2700s .work/tmp/pytest-env/bin/pytest -q --tb=no --noconftest -p no:cacheprovider f"tests/upstream/test_delivery.py::{test}"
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

proc live(key: Str, origin: Str) {
  let destination = p".work/tmp/live-destination.json"
  let result = p".work/tmp/live-result.json"
  if args == ["live-destination"] {
    destination.write_atomic(json.encode({identity: origin, key: key})?)
    run chmod 600 $destination
    return
  }
  if args == ["live-check"] {
    let data = json.decode(result.read_text()?)?.require(Record)?
    guard json.get(data, ["observer"], null).require(Str)? == origin and
          json.get(data, ["candidate"], null).require(Str)? != origin else { fail "wrong observer" }
    verify(data, "test_live_probe")
    return
  }
  if result.exists() { result.remove() }
  let target = json.decode(destination.read_text()?)?
  let identity = json.get(target, ["identity"], null).require(Str)?
  let public_key = json.get(target, ["key"], null).require(Str)?
  guard rx"^[0-9a-f]{64}$".matches(identity) and identity != origin and public_key != key and
        rx"^[a-f0-9]{32}$".matches(public_key) else { fail "requires a separate observer project" }
  let revision = e"TINYSENTRY_REVISION"?
  guard rx"^[0-9a-f]{40}$".matches(revision) else { fail "expected full candidate revision" }
  let gateway = (run.text docker --host unix:///var/run/docker.sock inspect --format "{{range .NetworkSettings.Networks}}{{.Gateway}}{{end}}" tinysentry-web-1).trim()
  guard rx"^172\.(1[6-9]|2[0-9]|3[01])\.[0-9]{1,3}\.1$".matches(gateway) else { fail "requires the isolated Compose bridge" }
  guard traffic.sample()?.services.len() == 23 else { fail "requires compact candidate" }
  let tags = {revision: revision, trial: (run.text openssl rand -hex 16).trim(), runtime: "compact",
              scenario: "django-orm", configuration: hash.digest_file(p"oci/compact.yaml", "sha256")?.hex()}
  let request = json.encode({dsn: f"http://{public_key}@{gateway}:19000/1", tags: tags})?
  let script = p"tests/fixtures/live_observer.py".read_text()?
  let out = fs.temp_sibling(result)?
  defer out.remove()
  let argv = ["docker", "--host", "unix:///var/run/docker.sock", "exec", "-i", "tinysentry-web-1", "python", "-B", "-c", script]
  let command = process.command_argv("docker", argv, stdin: bytes.from_text(request), stdout: out, timeout: 120s, accept: [0])
  let _ = process.run(command)?
  let probe = json.decode(out.read_text()?.trim().lines()[-1])?.require(Record)?
  result.write_atomic(json.encode({observer: identity, candidate: origin, probe: probe})?)
}

proc main() {
  guard args.len() == 1 and args[0] in ["traffic", "recover-taskbroker", "observe", "sustain", "live-destination", "live-probe", "live-check"] and p".work/tmp/tinysentry/.initialized".read_text()? == "feature-complete\n" and env.get_or("TINYSENTRY_DISPOSABLE", "")? == "1" else {
    fail "requires a disposable full guest and TINYSENTRY_DISPOSABLE=1"
  }
  let binding = run.text docker --host unix:///var/run/docker.sock port tinysentry-nginx-1 80/tcp
  guard binding.trim() == "127.0.0.1:9000" else { fail "expected the TinySentry loopback proxy" }
  let identity = profiles.relay_id(p".work/tmp/tinysentry/relay/credentials.json".read_text()?)?
  let origin = bytes.from_text(identity).sha256().hex()
  let query = "SELECT public_key FROM sentry_projectkey WHERE project_id = 1"
  let key = (run.text docker --host unix:///var/run/docker.sock exec tinysentry-postgres-1 psql -XAt -U postgres -d postgres -c $query).trim()
  guard rx"^[0-9a-f]{32}$".matches(key) else { fail "expected a single local project key" }
  if args[0].starts_with("live-") {
    live(key, origin)
    return
  }
  if args == ["observe"] {
    record_observation(key, origin)
    return
  }
  let report = p".work/tmp/traffic.json"
  if report.exists() { report.remove() }
  let recovery = args == ["recover-taskbroker"]
  let sustain = args == ["sustain"]
  let rate = env.get_or("TINYSENTRY_RPS", if sustain { "10" } else { "1" })? as Int
  let seconds = env.get_or("TINYSENTRY_SECONDS", if sustain { "300" } else if recovery { "120" } else { "10" })? as Int
  let seed_value = env.get_or("TINYSENTRY_SEED", "0")? as Int
  let nonce = (run.text openssl rand -hex 16).trim()
  let scenario = env.get_or("TINYSENTRY_SCENARIO", "mixed")?
  guard scenario in ["errors", "mixed"] else { fail "expected mixed or errors" }
  let mixed = scenario == "mixed"
  if sustain {
    let _ = budget.sample(p"/proc/meminfo".read_lines()?, p"/proc/vmstat".read_lines()?, 8)?
    let cpus = run.text getconf _NPROCESSORS_ONLN
    guard cpus.trim() == "4" else { fail "sustain requires four guest CPUs" }
  }
  guard !recovery or (rate == 1 and seconds == 120 and mixed and seed_value == 0) else { fail "recovery requires 120 mixed requests at 1/s, seed 0" }
  let baseline = traffic.assignments()?
  let events = traffic.corpus(nonce, seed_value, rate, seconds, mixed, sustain)?
  let initial = traffic.sample()?
  guard !(sustain or recovery) or initial.services.len() == 23 else { fail "requires compact execution" }
  if sustain or recovery { print --flush (json.encode({start_offsets: baseline.ends})?) }
  let trial = traffic.send(events, rate, key, mixed, recovery)?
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
  var poll_ns = time.monotonic()? - first_at
  var polls = 1
  var rows = first
  var last_pending = first
  for _ in range(60) {
    break when rows.len() >= events.len()
    last_pending = rows
    time.sleep(1s)
    let poll_start = time.monotonic()?
    rows = traffic.stored(nonce[..16], mixed)?
    poll_ns += time.monotonic()? - poll_start
    polls += 1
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
  if recovery or sustain {
    let current = traffic.assignments()?
    let counts = traffic.volume(baseline, current)?
    if sustain { print --flush (json.encode({records: counts})?) }
    if recovery {
      let outage = trial.outage.require(traffic.Interruption)?
      let overlap = traffic.overlap(receipts, outage)?
      print --flush (json.encode({overlap: overlap, unassigned: outage.offsets, recovered: current.worker, records: counts})?)
      traffic.recovered(outage.offsets, current.worker)
    }
    traffic.exactly(counts, events.len() / 3)
    if recovery {
      broker.verify(baseline.worker.end, current.worker.end, events.len() / 3)
      let retried = traffic.sample()?
      guard initial.services == retried.services and initial.oom == retried.oom else { fail "service change or OOM during retry" }
    }
  }
  let pending = traffic.backlog(events, receipts, first, first_at)?
  let samples = [traffic.backlog(events, receipts, check.rows, check.at)? for check in trial.samples]
  let backlog = [@samples, pending]
  let memory = [check.available for check in trial.samples]
  let available = [initial.available, @memory, after.available, final.available] |> sort |> collect()
  let drain_ms = (drained - finished[-1]) / 1000000
  let usage = traffic.cpu_delta(initial.cpu, after.cpu)?
  var cpu = 0
  for {value} in usage { cpu += value }
  guard after.io_some_us >= initial.io_some_us else { fail "I/O pressure counter reset" }
  let result = {schema: 2, guest_io_some_us: after.io_some_us - initial.io_some_us, delivery: delivery, stored: rows.len(), pending_first_poll: events.len() - first.len(),
                backlog: backlog, drain_ms: drain_ms, storage_polls: polls, storage_poll_ms: poll_ns / 1000000,
                before_first_poll_ms: (first_at - finished[-1]) / 1000000,
                pending_before_confirmation: traffic.backlog(events, receipts, last_pending, drained)?.pending,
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
    traffic.qualify(backlog, drain_ms, available[0], lookups.len(), rate)
  }
  return when recovery
  report.write_atomic(json.encode({origin: origin, duration_ms: duration, offered: receipts.len(), accepted: accepted, metrics: metrics})?)
}

main()
