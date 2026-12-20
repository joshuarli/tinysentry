##! Compare synthetic application observations across independent installations.

type Event = {group: Str, message: Str}
type Snapshot = {events: Map[Event], facts: Map[Str]}

proc snapshot(input: Str) -> Result[Snapshot, Error] {
  let value = json.decode(input)?
  guard json.get(value, ["schema"], null).require(Int)? == 2 else { fail "unsupported schema" }
  let facts = json.get(value, ["facts"], null).require(Map[Str])?
  let required = ["anonymous", "authenticated", "logout", "cron_error", "cron_ok", "source_map",
                  "attachment", "span_parent", "log", "cart_count", "cart_latency", "cart_depth"]
  guard set.from(facts.keys()) == set.from(required) else { fail "incomplete application evidence" }
  for name in required {
    guard facts.get(name)?.trim() != "" else { fail f"empty result for {name}" }
  }
  let rows = json.get(value, ["events"], null).require(List[Record])?
  guard !rows.is_empty() else { fail "empty events" }
  var result: Map[Event] = {}
  for row in rows {
    let name = json.get(row, ["case"], null).require(Str)?
    let group = json.get(row, ["group"], null).require(Str)?
    let message = json.get(row, ["message"], null).require(Str)?
    guard name != "" and group != "" and message != "" else { fail "empty event field" }
    guard name not in result else { fail "duplicate case" }
    result = result.set(name, {group: group, message: message})
  }
  Ok({events: result, facts: facts})
}

## Require a bijection between observed groups, independently of case order.
export proc compare(reference: Str, candidate: Str) -> Result[Int, Error] {
  let baseline = snapshot(reference)?
  let trial = snapshot(candidate)?
  for {key, value} in baseline.facts {
    guard trial.facts.get(key)? == value else { fail f"application result changed for {key}" }
  }
  let expected = baseline.events
  let actual = trial.events
  guard expected.len() == actual.len() else { fail "different event counts" }
  var forward: Map[Str] = {}
  var reverse: Map[Str] = {}
  for {key, value} in expected {
    let other = actual.get(key)?
    guard value.message == other.message else { fail "message changed" }
    guard (forward.get(value.group) ?? other.group) == other.group and
          (reverse.get(other.group) ?? value.group) == value.group else { fail "group partition changed" }
    forward = forward.set(value.group, other.group)
    reverse = reverse.set(other.group, value.group)
  }
  expected.len()
}
