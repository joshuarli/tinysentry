##! Capture public synthetic fields only. SDK contexts can contain local machine data.

proc fixture(line: Str, kind: Str, filename: Str) -> Result[Record, Error] {
  let event = json.decode(line)?
  let values = json.get(event, ["exception", "values"], null).require(List[Record])?
  guard values.len() == 1 else { fail "expected a single exception" }
  let error = values[0]
  let frames = json.get(error, ["stacktrace", "frames"], null).require(List[Record])?
  guard !frames.is_empty() and json.get(frames[-1], ["function"], "").require(Str)? == "checkout" else { fail "missing checkout frame" }
  let lineno = json.get(frames[-1], ["lineno"], null).require(Int)?
  let message = json.get(error, ["value"], "").require(Str)?
  let mechanism = json.get(error, ["mechanism", "type"], "").require(Str)?
  let handled = json.get(error, ["mechanism", "handled"], null).require(Bool)?
  let detail = json.get(event, ["extra", "detail"], "").require(Str)?
  guard json.get(error, ["type"], "").require(Str)? == kind and rx"^synthetic (checkout|cart|timeout|payment)$".matches(message) and
        mechanism == "generic" and (detail == "" or detail == ["synthetic payload " for _ in range(128)].join("")) else { fail "unexpected fixture" }
  let platform = json.get(event, ["platform"], "").require(Str)?
  let name = json.get(event, ["sdk", "name"], "").require(Str)?
  let version = json.get(event, ["sdk", "version"], "").require(Str)?
  guard platform in ["node", "python"] and name in ["sentry.python", "sentry.javascript.node"] and
        rx"^[0-9]+\.[0-9]+\.[0-9]+$".matches(version) else { fail "unexpected SDK" }
  Ok({platform: platform, sdk: {name: name, version: version}, environment: "synthetic", release: "checkout@1.0.0",
      extra: {detail: detail}, exception: {values: [{type: kind, value: message, mechanism: {type: mechanism, handled: handled},
      stacktrace: {frames: [{filename: filename, function: "checkout", lineno: lineno}]}}]}})
}

let scratch = p".work/tmp".resolve()?
let clean = ["-i", f"HOME={scratch}", f"TMPDIR={scratch}", f"NODE_PATH={scratch}/js/node_modules"]
let python = (run.text --timeout=20s env @clean .work/tmp/sdk/bin/python -I tests/fixtures/capture.py).trim().lines()
let node = (run.text --timeout=20s env @clean .work/tmp/js/node tests/fixtures/capture.cjs).trim().lines()
exit 2 unless python.len() == 5 and node.len() == 1
let events = [fixture(python[0], "ValueError", "capture.py")?, fixture(node[0], "TypeError", "capture.cjs")?,
              fixture(python[1], "TimeoutError", "capture.py")?, fixture(python[2], "RuntimeError", "capture.py")?]
let tx = json.decode(python[3])?
let transaction = json.get(tx, ["transaction"], "").require(Str)?
let op = json.get(tx, ["contexts", "trace", "op"], "").require(Str)?
let span = json.get(tx, ["spans", 0, "op"], "").require(Str)?
let description = json.get(tx, ["spans", 0, "description"], "").require(Str)?
let log = json.get(json.decode(python[4])?, ["items", 0], null).require(Record)?
let level = json.get(log, ["level"], "").require(Str)?
let body = json.get(log, ["body"], "").require(Str)?
exit 2 unless transaction == "checkout" and op == "task" and span == "db" and description == "read" and level == "info" and body == "synthetic checkout"
let trace = {transaction: transaction, op: op, span: span, description: description}
p"reference/traffic-v1.json".write_atomic(json.encode({schema: 1, events: events, trace: trace, log: {level: level, body: body}})? + "\n")
