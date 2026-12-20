##! Synthetic application traffic for disposable loopback guests.
use rollup

const SENDERS = 16
const EVENT_TOPICS = ["ingest-events", "events", "ingest-transactions", "transactions"]
const SUSTAINED_RATES = [10, 20, 30, 50, 100]

## Committed and end offsets must explain the reported lag on the pinned partition.
export type Offsets = {committed: Int, end: Int, lag: Int}

## Log ends for the fixed single-partition topics and Taskbroker's commit position.
export type Kafka = {worker: Offsets, ends: Map[Int]}

## One scheduled envelope and its application-level expectations.
export type Event = {kind: Str, id: Str, expected: Map[Str], body: Str}
## Monotonic dispatch and completion times. Status zero means transport failure.
export type Receipt = {sent_ns: Int, done_ns: Int, late_us: Int, status: Int}

## Schedule a bounded trial. The seed controls the mix, the nonce isolates each trial.
export proc corpus(nonce: Str, seed: Int, rate: Int, seconds: Int, mixed = false, sustain = false) -> Result[List[Event], Error] {
  guard rx"^[0-9a-f]{32}$".matches(nonce) and seed >= 0 and seed <= 65535 else { fail "invalid trial identity or seed" }
  if sustain {
    guard rate in SUSTAINED_RATES and seconds == 300 and mixed and seed == 0 else { fail "expected five minutes of mixed seed 0 at a sustained rate" }
  } else {
    guard rate in [1, @SUSTAINED_RATES, 500, 1000, 5000] and seconds >= 1 and seconds <= 300 and rate * seconds <= 5000 else {
      fail "expected a ladder rate and 1–300 seconds, at most 5000 envelopes"
    }
  }
  let source = json.decode(p"reference/traffic-v1.json".read_text()?)?
  let templates = json.get(source, ["events"], null).require(List[Map[Any]])?
  guard json.get(source, ["schema"], null).require(Int)? == 1 and templates.len() == 4 else { fail "unexpected corpus" }
  guard !mixed or rate * seconds >= 3 else { fail "mixed replay needs at least three envelopes" }
  let trace = json.get(source, ["trace"], null).require(Record)?
  let log = json.get(source, ["log"], null).require(Record)?
  let now = time.now() / 1000
  let events = collect {
    for i in range(rate * seconds) {
      let id = nonce[..16] + bytes.from_text(f"{nonce}-{i}").sha256().hex()[..16]
      let index = if mixed { i / 3 } else { i }
      let kind = (index + seed + index / 4 * (seed / 4)) % 4
      if mixed and i % 3 != 0 {
        let trace_id = nonce[..16] + bytes.from_text(f"trace-{nonce}-{index}").sha256().hex()[..16]
        let parent = trace_id[16..]
        let child = bytes.from_text(trace_id).sha256().hex()[..16]
        let end = now + i / rate
        if i % 3 == 1 {
          let header = json.encode({event_id: id})?
          let item = json.encode({type: "transaction", content_type: "application/json"})?
          let tx = json.encode({event_id: id, type: "transaction", transaction: json.get(trace, ["transaction"], null).require(Str)?,
            platform: "python", start_timestamp: end - 1, timestamp: end,
            contexts: {trace: {trace_id: trace_id, span_id: parent, op: json.get(trace, ["op"], null).require(Str)?}},
            spans: [{trace_id: trace_id, span_id: child, parent_span_id: parent, start_timestamp: end - 1, timestamp: end,
              op: json.get(trace, ["span"], null).require(Str)?, description: json.get(trace, ["description"], null).require(Str)?}]})?
          let expected: Map[Str] = {trace: trace_id, child: child, parent: parent}
          yield {kind: "transaction", id: id, expected: expected, body: f"{header}\n{item}\n{tx}\n"}
        } else {
          let message = json.get(log, ["body"], null).require(Str)? + " " + id
          let item = json.encode({type: "log", item_count: 1, content_type: "application/vnd.sentry.items.log+json"})?
          let payload = json.encode({items: [{timestamp: end, trace_id: trace_id, span_id: child, body: message,
              level: json.get(log, ["level"], null).require(Str)?, attributes: {}}]})?
          let expected: Map[Str] = {trace: trace_id, message: message}
          yield {kind: "log", id: trace_id, expected: expected, body: "{}\n" + item + "\n" + payload + "\n"}
        }
        continue
      }
      let group = if kind == 3 { f"unique-{i}" } else { f"shared-{kind}" }
      let template = templates[kind]
      let message = json.get(template, ["exception", "values", 0, "value"], null).require(Str)?
      let header = json.encode({event_id: id})?
      let item = json.encode({type: "event"})?
      let event = json.encode(template.set("event_id", id).set("fingerprint", [nonce, group]))?
      let expected: Map[Str] = {group: group, message: message}
      yield {kind: "error", id: id, expected: expected, body: f"{header}\n{item}\n{event}\n"}
    }
  }
  Ok(events)
}

## Nearest-rank quantiles for measured integer samples.
export proc distribution(values: List[Int]) -> Result[Record, Error] {
  guard !values.is_empty() else { fail "no measurements" }
  let ordered = values |> sort |> collect()
  let n = ordered.len()
  Ok({p50: ordered[(n * 50 - 1) / 100], p95: ordered[(n * 95 - 1) / 100], p99: ordered[(n * 99 - 1) / 100], max: ordered[n - 1]})
}

## Send only to the loopback project. Late requests cannot silently turn into a lower rate.
export proc post(key: Str, body: Str, due: Int) -> Result[Receipt, Error] {
  guard rx"^[a-f0-9]{32}$".matches(key) else { fail "invalid project key" }
  let remaining = due - time.monotonic()?
  if remaining > 0 { time.sleep((remaining + 999999) / 1000000 * 1ms) }
  let sent = time.monotonic()?
  let late = (sent - due) / 1000
  let response = net.request({method: "POST", url: "http://127.0.0.1:9000/api/1/envelope/",
      headers: [{name: "Content-Type", value: "application/x-sentry-envelope"},
                {name: "X-Sentry-Auth", value: f"Sentry sentry_version=7, sentry_key={key}"}],
      body_text: body, redirects: 0, timeout: 5s, max_body_bytes: 4096, pool: "traffic"})
  let status = if let Ok(reply) = response { reply.status } else { 0 }
  Ok({sent_ns: sent, done_ns: time.monotonic()?, late_us: late, status: status})
}

## Reject duplicate rows as well as substitutions with an equal total count.
export proc reconcile(expected: List[Str], stored: List[Str]) {
  guard !expected.is_empty() and set.from(expected).len() == expected.len() else { fail "invalid expected IDs" }
  guard stored.len() == expected.len() and set.from(expected) == set.from(stored) else {
    fail f"expected {expected.len()} items, stored {stored.len()} rows and {set.from(stored).len()} distinct IDs"
  }
}

## Read the current trial's IDs. A repeated row must survive until reconciliation.
export proc stored(prefix: Str, mixed: Bool) -> Result[List[Str], Error] {
  guard rx"^[a-f0-9]{16}$".matches(prefix) else { fail "invalid trial prefix" }
  let errors = f"SELECT concat('error:', replaceAll(toString(event_id), '-', '')) FROM errors_local WHERE startsWith(replaceAll(toString(event_id), '-', ''), '{prefix}')"
  let transactions = f"SELECT concat('transaction:', replaceAll(toString(event_id), '-', '')) FROM transactions_local WHERE startsWith(replaceAll(toString(event_id), '-', ''), '{prefix}')"
  let logs = f"SELECT concat('log:', replaceAll(toString(trace_id), '-', '')) FROM eap_items_1_local WHERE item_type = 3 AND startsWith(replaceAll(toString(trace_id), '-', ''), '{prefix}')"
  let query = if mixed { [errors, transactions, logs].join(" UNION ALL ") } else { errors }
  let rows = run.text --timeout=15s docker --host unix:///var/run/docker.sock exec tinysentry-clickhouse-1 clickhouse-client -q $query
  Ok([row for row in rows.lines() if row != ""])
}

## Count acknowledged envelopes still absent from storage by family.
export proc backlog(events: List[Event], receipts: List[Receipt], rows: List[Str], at: Int) -> Result[Record, Error] {
  guard !events.is_empty() and events.len() == receipts.len() else { fail "incomplete receipts" }
  let stored_ids = set.from(rows)
  guard stored_ids.len() == rows.len() else { fail "duplicate during replay" }
  var counts: Map[Int] = {error: 0, transaction: 0, log: 0}
  var accepted = 0
  for i, event in events {
    let reply = receipts[i]
    continue when reply.done_ns > at or reply.status != 200
    accepted += 1
    if f"{event.kind}:{event.id}" not in stored_ids {
      counts = counts.set(event.kind, counts.get(event.kind)? + 1)
    }
  }
  Ok({elapsed_ms: (at - receipts[0].sent_ns) / 1000000, accepted: accepted, pending: counts})
}

## Enforce the compact five-minute budget after full identity reconciliation.
export proc qualify(backlog: List[Record], drain_ms: Int, available_kib: Int, lookups: Int, rate: Int) {
  guard rate in SUSTAINED_RATES else { fail "invalid sustained rate" }
  guard backlog.len() == 30 else { fail "expected thirty backlog observations" }
  guard drain_ms >= 0 and drain_ms <= 10000 else { fail "storage drain exceeded ten seconds" }
  guard available_kib >= 524288 else { fail "less than 512 MiB available" }
  guard lookups == rate * 108 else { fail "incomplete error and dataset lookups" }
  for index, point in backlog {
    let elapsed = json.get(point, ["elapsed_ms"], null).require(Int)?
    let boundary = (index + 1) * 10000
    guard elapsed >= boundary - 1000 and elapsed <= boundary + 1000 else { fail "missed backlog observation" }
    var total = 0
    for kind in ["error", "transaction", "log"] {
      let count = json.get(point, ["pending", kind], null).require(Int)?
      guard count >= 0 else { fail "negative backlog" }
      total += count
    }
    guard total <= rate * 10 else { fail "backlog exceeded ten seconds of traffic" }
  }
}

## Keep storage observations local until after the timed drain.
export type Observation = {at: Int, rows: List[Str], available: Int}

## Timestamps bound the period known to be frozen and the first confirmed resume.
export type Interruption = {paused_ns: Int, sampled_ns: Int, resumed_ns: Int, offsets: Offsets}

## A replay's HTTP receipts and periodic storage observations.
export type Trial = {receipts: List[Receipt], samples: List[Observation], outage: Interruption?}

## Allow one in-flight response per sender at a sampling boundary.
export proc capacity_probe(index: Int, stored_count: Int, available: Int, rate: Int) {
  guard available >= 524288 else { fail "capacity trial below 512 MiB available" }
  let minimum_accepted = index - SENDERS
  guard minimum_accepted - stored_count <= rate * 10 else {
    fail f"capacity backlog after {index} scheduled requests, only {stored_count} stored"
  }
}

proc observe(prefix: Str, mixed: Bool, start: Int, count: Int, rate: Int) -> Result[List[Observation], Error] {
  let samples = collect {
    for i in range((count - 1) / (rate * 10)) {
      let due = start + (i + 1) * 10000000000
      let remaining = due - time.monotonic()?
      if remaining > 0 { time.sleep((remaining + 999999) / 1000000 * 1ms) }
      let at = time.monotonic()?
      let rows = stored(prefix, mixed)?
      let available = rollup.kib(p"/proc/meminfo".read_lines()?, "MemAvailable")?
      guard available >= 262144 else { fail "memory pressure during replay" }
      if count > 5000 { capacity_probe((i + 1) * rate * 10, rows.len(), available, rate) }
      yield {at: at, rows: rows, available: available}
    }
  }
  Ok(samples)
}

## Each sender owns every sixteenth deadline. Restore ledger order for comparison.
export proc send(events: List[Event], rate: Int, key: Str, mixed: Bool, recovery = false) -> Result[Trial, Error] {
  let count = events.len()
  let prefix = events[0].id[..16]
  let start = time.monotonic()? + 500000000
  let jobs = if recovery { SENDERS + 2 } else { SENDERS + 1 }
  let lanes = range(jobs) |> par-map(jobs:) { |slot|
    let outage: Interruption? = if slot == SENDERS + 1 { interrupt_broker(start)? } else { null }
    let samples: List[Observation] = if slot == SENDERS { observe(prefix, mixed, start, count, rate)? } else { [] }
    let receipts = collect {
      for n in range((count + SENDERS - 1) / SENDERS) {
        let index = n * SENDERS + slot
        break when slot >= SENDERS or index >= count
        let reply = post(key, events[index].body, start + index * 1000000000 / rate)?
        guard count <= 5000 or (reply.status == 200 and reply.late_us <= 100000) else {
          fail f"capacity request {index + 1}: HTTP {reply.status}, dispatch lag {reply.late_us} us"
        }
        yield reply
      }
    }
    {receipts: receipts, samples: samples, outage: outage}
  } |> collect()
  let receipts = [lanes[i % SENDERS].receipts[i / SENDERS] for i in range(count)]
  Ok({receipts: receipts, samples: lanes[SENDERS].samples, outage: lanes[-1].outage})
}

## Container and guest counters bracket dispatch through the storage check.
export type Sample = {services: List[Str], oom: Str, cpu: Map[Int], pss: Int, available: Int, written: Int, io_some_us: Int}

## Compare cgroup counters only for an unchanged set of services.
export proc cpu_delta(before: Map[Int], after: Map[Int]) -> Result[Map[Int], Error] {
  guard !before.is_empty() and set.from(before.keys()) == set.from(after.keys()) else { fail "CPU service set changed" }
  var usage: Map[Int] = {}
  for {key, value} in before {
    let current = after.get(key)?
    guard value >= 0 and current >= value else { fail "invalid CPU counters" }
    usage = usage.set(key, current - value)
  }
  Ok(usage)
}

## Count service CPU and guest virtio disk writes, including unrelated guest activity.
export proc sample() -> Result[Sample, Error] {
  let format = "{{.ID}} {{.Status}}"
  let ps = run.text docker --host unix:///var/run/docker.sock ps --no-trunc --filter "label=com.docker.compose.project=tinysentry" --format $format
  let ids = [line.split(" ")[0] for line in ps.trim().lines()] |> sort |> collect()
  guard ids.len() in [23, 53] and !("unhealthy" in ps) and !("starting" in ps) else { fail "need a healthy standard or compact guest" }
  let state = run.text docker --host unix:///var/run/docker.sock inspect --format "{{.Id}} {{.State.StartedAt}} {{.RestartCount}} {{.State.OOMKilled}}" @ids
  for row in state.trim().lines() {
    guard row.ends_with(" 0 false") else { fail "restarted or OOM-killed container" }
  }
  let mode = if ids.len() == 23 { ["compact"] } else { [] }
  let raw = run.text sh scripts/xsh/run scripts/reference/memory.xsh tinysentry @mode
  let data = json.decode(raw)?
  let services = json.get(data, ["services"], null).require(List[Record])?
  var cpu: Map[Int] = {}
  for service in services {
    let name = json.get(service, ["service"], null).require(Str)?
    cpu = cpu.set(name, json.get(service, ["cpu_usec"], null).require()?)
  }
  guard cpu.len() == ids.len() else { fail "incomplete service CPU sample" }
  let oom = [row for row in p"/proc/vmstat".read_lines()? if row.starts_with("oom_kill ")]
  let memory = p"/proc/meminfo".read_lines()?
  let available = rollup.kib(memory, "MemAvailable")?
  guard rollup.kib(memory, "SwapTotal")? == 0 and available >= 262144 else { fail "guest memory limit" }
  let io = p"/proc/pressure/io".read_lines()?[0].split(" ")
  guard io[0] == "some" and io[-1].starts_with("total=") else { fail "expected Linux I/O pressure totals" }
  let stats = [field for field in p"/sys/block/vda/stat".read_text()?.trim().split(" ") if field != ""]
  Ok({services: state.trim().lines(), oom: oom[0], cpu: cpu, pss: json.get(data, ["pss_kib"], null).require()?,
      available: available, written: stats[6] as Int * 512, io_some_us: io[-1][6..] as Int})
}

## Only a paused Taskbroker should lack its taskworker assignment.
export proc check_assignments(description: Str, paused = false) -> Result[Kafka, Error] {
  let required = ["taskworker/taskworker", "ingest-occurrences/ingest-occurrences", "ingest-consumer/ingest-events",
                  "ingest-consumer/ingest-transactions", "snuba-consumers/events", "transactions_group/transactions", "eap_items_group/snuba-items"]
  let header = ["GROUP", "TOPIC", "PARTITION", "CURRENT-OFFSET", "LOG-END-OFFSET", "LAG", "CONSUMER-ID", "HOST", "CLIENT-ID"]
  var ends: Map[Int] = {}
  var worker = []
  var seen_header = false
  for row in description.lines() {
    let fields = [value for value in row.split(" ") if value != ""]
    continue when fields.is_empty()
    if fields[0] == "GROUP" {
      guard fields == header else { fail "unexpected Kafka assignment columns" }
      seen_header = true
      continue
    }
    guard seen_header and fields.len() == header.len() else { fail "unexpected Kafka assignment row" }
    let path = fields[0] + "/" + fields[1]
    continue when path not in required
    let task = path == "taskworker/taskworker"
    let unassigned = fields[6] == "-"
    guard fields[2] == "0" and unassigned == (task and paused) and fields[1] not in ends else {
      fail f"unexpected Kafka partition or owner for {path}"
    }
    if task { worker = fields }
    guard rx"^[0-9]+$".matches(fields[4]) else { fail f"missing log end for {path}" }
    ends = ends.set(fields[1], fields[4] as Int)
  }
  for path in required {
    guard path.split("/")[1] in ends else { fail f"missing Kafka partition for {path}" }
  }
  Ok({worker: offsets(worker)?, ends: ends})
}

## Count records before storage compaction can erase duplicate error or transaction IDs.
export proc volume(before: Kafka, after: Kafka) -> Result[Map[Int], Error] {
  var counts: Map[Int] = {}
  for topic in EVENT_TOPICS {
    let delta = after.ends.get(topic)? - before.ends.get(topic)?
    guard delta >= 0 else { fail f"Kafka log end moved backwards on {topic}" }
    counts = counts.set(topic, delta)
  }
  Ok(counts)
}

## The dedicated guest must have no competing producers during the trial.
export proc exactly(counts: Map[Int], expected: Int) {
  for topic in EVENT_TOPICS {
    let value = counts.get(topic)?
    guard value == expected else { fail f"expected {expected} Kafka records on {topic}, observed {value}" }
  }
}

proc offsets(row: List[Str]) -> Result[Offsets, Error] {
  guard rx"^[0-9]+$".matches(row[3]) and rx"^[0-9]+$".matches(row[4]) and rx"^[0-9]+$".matches(row[5]) else {
    fail "taskworker needs an established offset"
  }
  let committed = row[3] as Int
  let end = row[4] as Int
  let lag = row[5] as Int
  guard committed >= 0 and lag >= 0 and end - committed == lag else { fail "inconsistent taskworker offsets" }
  Ok({committed: committed, end: end, lag: lag})
}

## Confirm the broker consumed through the entire observed outage.
export proc recovered(stalled: Offsets, current: Offsets) {
  guard stalled.lag > 0 and current.committed >= stalled.end else { fail "taskworker backlog did not recover" }
}

## Query all required assignments through the guest's pinned Kafka CLI.
export proc assignments(paused = false) -> Result[Kafka, Error] {
  let groups = run.text --timeout=30s docker --host unix:///var/run/docker.sock exec tinysentry-kafka-1 kafka-consumer-groups --bootstrap-server localhost:9092 --describe --all-groups --timeout 10000
  check_assignments(groups, paused)
}

proc resume_broker(id: Str) {
  let _ = run.text --timeout=30s docker --host unix:///var/run/docker.sock unpause $id
}

proc interrupt_broker(start: Int) -> Result[Interruption, Error] {
  let broker = run.text docker --host unix:///var/run/docker.sock ps -q --no-trunc --filter label=com.docker.compose.project=tinysentry --filter label=com.docker.compose.service=taskbroker
  let id = broker.trim()
  guard rx"^[a-f0-9]{64}$".matches(id) else { fail "expected one local taskbroker" }
  let remaining = start + 10000000000 - time.monotonic()?
  guard remaining > 0 else { fail "late fault injection" }
  time.sleep((remaining + 999999) / 1000000 * 1ms)
  let frozen = freeze_broker(id)?
  Ok({paused_ns: frozen.paused_ns, sampled_ns: frozen.sampled_ns, resumed_ns: time.monotonic()?, offsets: frozen.offsets})
}

type Frozen = {paused_ns: Int, sampled_ns: Int, offsets: Offsets}

proc freeze_broker(id: Str) -> Result[Frozen, Error] {
  let _ = run.text --timeout=30s docker --host unix:///var/run/docker.sock pause $id
  defer resume_broker(id)
  let paused = time.monotonic()?
  time.sleep(67s)
  let checkpoint = assignments(true)?
  Ok({paused_ns: paused, sampled_ns: time.monotonic()?, offsets: checkpoint.worker})
}

## Require acknowledged work before, during and after the interruption.
export proc overlap(receipts: List[Receipt], outage: Interruption) -> Result[Record, Error] {
  let before = [r for r in receipts if r.status == 200 and r.done_ns <= outage.paused_ns].len()
  let during = [r for r in receipts if r.status == 200 and r.sent_ns >= outage.paused_ns and r.done_ns <= outage.sampled_ns].len()
  let after = [r for r in receipts if r.status == 200 and r.sent_ns >= outage.resumed_ns].len()
  guard before > 0 and during > 0 and after > 0 else { fail "traffic did not span taskbroker interruption" }
  Ok({before: before, during: during, after: after, pause_to_resume_ms: (outage.resumed_ns - outage.paused_ns) / 1000000})
}
