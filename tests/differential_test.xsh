use differential

test equivalent_partitions_ignore_order_and_identifiers {
  let reference = json.encode({schema: 1, events: [{case: "a", group: "1", message: "A"}, {case: "b", group: "1", message: "B"}, {case: "c", group: "2", message: "C"}]})?
  let candidate = json.encode({schema: 1, events: [{case: "c", group: "9", message: "C"}, {case: "b", group: "8", message: "B"}, {case: "a", group: "8", message: "A"}]})?
  assert differential.compare(reference, candidate)? == 3
  assert differential.compare(reference, candidate.replace("\"group\":\"9\"", with: "\"group\":\"8\"")) is Err(_)
  assert differential.compare(reference, candidate.replace("\"message\":\"A\"", with: "\"message\":\"changed\"")) is Err(_)
  assert differential.compare(reference, candidate.replace("\"case\":\"a\"", with: "\"case\":\"b\"")) is Err(_)
  assert differential.compare(reference, candidate.replace("\"case\":\"a\"", with: "\"case\":\"d\"")) is Err(_)
  let split = json.encode({schema: 1, events: [{case: "c", group: "9", message: "C"}, {case: "b", group: "8", message: "B"}, {case: "a", group: "7", message: "A"}]})?
  assert differential.compare(reference, split) is Err(_)
}

test rejects_invalid_inputs {
  let valid = json.encode({schema: 1, events: [{case: "a", group: "1", message: "A"}]})?
  let empty = json.encode({schema: 1, events: []})?
  let missing = json.encode({schema: 1, events: [{case: "a", group: "1"}]})?
  let blank = json.encode({schema: 1, events: [{case: "", group: "1", message: "A"}]})?
  for invalid in ["", "{}", empty, missing, blank] {
    assert differential.compare(valid, invalid) is Err(_)
    assert differential.compare(invalid, valid) is Err(_)
  }
}
