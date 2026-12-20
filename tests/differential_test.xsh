use differential

const FACTS: Map[Str] = {anonymous: "401", authenticated: "200", logout: "204/401", cron_error: "error/True",
                         cron_ok: "ok/False", source_map: "app.js:f:2:3", attachment: "synthetic.txt:21",
                         span_parent: "inner->outer", log: "example", cart_count: "counter",
                         cart_latency: "distribution", cart_depth: "gauge"}

test equivalent_partitions_ignore_order_and_identifiers {
  let reference = json.encode({schema: 2, facts: FACTS, events: [{case: "a", group: "1", message: "A"}, {case: "b", group: "1", message: "B"}, {case: "c", group: "2", message: "C"}]})?
  let candidate = json.encode({schema: 2, facts: FACTS, events: [{case: "c", group: "9", message: "C"}, {case: "b", group: "8", message: "B"}, {case: "a", group: "8", message: "A"}]})?
  assert differential.compare(reference, candidate)? == 3
  assert differential.compare(reference, candidate.replace("\"group\":\"9\"", with: "\"group\":\"8\"")) is Err(_)
  assert differential.compare(reference, candidate.replace("\"message\":\"A\"", with: "\"message\":\"changed\"")) is Err(_)
  assert differential.compare(reference, candidate.replace("\"case\":\"a\"", with: "\"case\":\"b\"")) is Err(_)
  assert differential.compare(reference, candidate.replace("\"case\":\"a\"", with: "\"case\":\"d\"")) is Err(_)
  for {key, value} in FACTS {
    let changed = candidate.replace(f"\"{value}\"", with: "\"different\"")
    assert differential.compare(reference, changed) is Err(_)
    let missing = candidate.replace(f"\"{key}\"", with: "\"extra\"")
    assert differential.compare(missing, missing) is Err(_)
  }
  let split = json.encode({schema: 2, facts: FACTS, events: [{case: "c", group: "9", message: "C"}, {case: "b", group: "8", message: "B"}, {case: "a", group: "7", message: "A"}]})?
  assert differential.compare(reference, split) is Err(_)
}

test rejects_invalid_inputs {
  let valid = json.encode({schema: 2, facts: FACTS, events: [{case: "a", group: "1", message: "A"}]})?
  let empty = json.encode({schema: 2, facts: FACTS, events: []})?
  let missing = json.encode({schema: 2, facts: FACTS, events: [{case: "a", group: "1"}]})?
  let blank = json.encode({schema: 2, facts: FACTS, events: [{case: "", group: "1", message: "A"}]})?
  for invalid in ["", "{}", empty, missing, blank] {
    assert differential.compare(valid, invalid) is Err(_)
    assert differential.compare(invalid, valid) is Err(_)
  }
}
