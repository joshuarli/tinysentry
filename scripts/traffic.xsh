##! Synthetic application traffic for disposable loopback guests.
use rollup

## One scheduled envelope and its application-level expectations.
export type Event = {kind: Str, id: Str, expected: Map[Str], body: Str}
## Monotonic dispatch and completion times. Status zero means transport failure.
export type Receipt = {sent_ns: Int, done_ns: Int, late_us: Int, status: Int}

## Schedule a bounded trial. The seed controls the mix, the nonce isolates each trial.
export proc corpus(nonce: Str, seed: Int, rate: Int, seconds: Int, mixed = false) -> Result[List[Event], Error] {
  guard rx"^[0-9a-f]{32}$".matches(nonce) and seed >= 0 and seed <= 65535 else { fail "invalid trial identity or seed" }
  guard rate in [1, 10, 100, 500, 1000, 5000] and seconds >= 1 and seconds <= 300 and rate * seconds <= 5000 else {
    fail "expected a ladder rate and 1–300 seconds, at most 5000 envelopes"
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
    fail f"expected {expected.len()} errors, stored {stored.len()} rows and {set.from(stored).len()} distinct IDs"
  }
}

## The sender uses absolute deadlines. A missed schedule invalidates the trial.
export proc send(events: List[Event], rate: Int, key: Str) -> Result[List[Receipt], Error] {
  let start = time.monotonic()? + 100000000
  let jobs = collect {
    for index, event in events { yield {body: event.body, due: start + index * 1000000000 / rate} }
  }
  let receipts = jobs |> par-map(jobs: 16) {
    post(key, .body, .due)?
  } |> collect()
  Ok(receipts)
}

## Container and guest counters bracket dispatch through the storage check.
export type Sample = {services: List[Str], oom: Str, cpu: Int, pss: Int, available: Int, written: Int}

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
  var cpu = 0
  for service in services { cpu += json.get(service, ["cpu_usec"], null).require(Int)? }
  let oom = [row for row in p"/proc/vmstat".read_lines()? if row.starts_with("oom_kill ")]
  let memory = p"/proc/meminfo".read_lines()?
  let available = rollup.kib(memory, "MemAvailable")?
  guard rollup.kib(memory, "SwapTotal")? == 0 and available >= 262144 else { fail "guest memory limit" }
  let stats = [field for field in p"/sys/block/vda/stat".read_text()?.trim().split(" ") if field != ""]
  Ok({services: state.trim().lines(), oom: oom[0], cpu: cpu, pss: json.get(data, ["pss_kib"], null).require()?,
      available: available, written: stats[6] as Int * 512})
}
