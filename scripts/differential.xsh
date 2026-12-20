##! Compare synthetic application observations across independent installations.

type Event = {group: Str, message: Str}

proc events(input: Str) -> Result[Map[Event], Error] {
  let value = json.decode(input)?
  guard json.get(value, ["schema"], null).require(Int)? == 1 else { fail "unsupported schema" }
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
  result
}

## Require a bijection between observed groups, independently of case order.
export proc compare(reference: Str, candidate: Str) -> Result[Int, Error] {
  let expected = events(reference)?
  let actual = events(candidate)?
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
