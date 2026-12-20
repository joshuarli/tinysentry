proc observe(command: List[Str], kind: Str, messages: List[Str]) {
  let scratch = p".work/tmp".resolve()?
  let paths = e"PATH"?
  let clean = ["-i", f"HOME={scratch}", f"TMPDIR={scratch}", f"PATH={paths}", f"NODE_PATH={scratch}/js/node_modules"]
  let result = run.capture --text --timeout=30s env @clean sentry local run --host 127.0.0.1 --port 38969 --timeout 20 --format json -f error -- @command
  guard result.status.ok else { fail f"local receiver failed for {kind}" }
  let observations = result.stdout.trim().split("\n")
  guard observations.len() == messages.len() else { fail f"unexpected {kind} envelope count" }
  let ids = collect {
    for i, line in observations {
      let row = json.decode(line)?
      let id = json.get(row, ["event_id"], "").require(Str)?
      guard json.get(row, ["schema_version"], 0).require(Int)? == 1 and
            json.get(row, ["type"], "").require(Str)? == "error" and
            json.get(row, ["error_type"], "").require(Str)? == kind and
            json.get(row, ["message"], "").require(Str)? == messages[i] and
            rx"^[a-f0-9]{32}$".matches(id) else { fail f"unexpected {kind} envelope at {i}" }
      yield id
    }
  }
  guard set.from(ids).len() == messages.len() else { fail "repeated event ID" }
  print f"{kind}: {messages.join(", ")}"
}

observe([".work/tmp/sdk/bin/python", "-I", "tests/fixtures/error.py"], "ValueError",
        ["tinysentry-python", "tinysentry-python", "tinysentry-control"])
observe([".work/tmp/js/node", "tests/fixtures/error.cjs"], "Error", ["tinysentry-node"])
