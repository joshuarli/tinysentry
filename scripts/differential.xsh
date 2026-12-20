##! Compare normalized synthetic event snapshots.
type Event = {case: Str, group: Str, message: Str}

proc events(input: Str) -> Result[List[Event], Error] {
  let value = json.decode(input)?
  guard json.get(value, ["schema"], null).require(Int)? == 1 else { fail "unsupported schema" }
  let rows = json.get(value, ["events"], null).require(List[Record])?
  guard !rows.is_empty() else { fail "empty events" }
  var result: List[Event] = []
  var cases: List[Str] = []
  for row in rows {
    let name = json.get(row, ["case"], null).require(Str)?
    let group = json.get(row, ["group"], null).require(Str)?
    let message = json.get(row, ["message"], null).require(Str)?
    guard name != "" and group != "" and message != "" else { fail "empty event field" }
    guard name not in cases else { fail "duplicate case" }
    cases = [@cases, name]
    result = [@result, {case: name, group: group, message: message}]
  }
  result
}

## Return the event count when case messages and group partitions match.
export proc compare(reference: Str, candidate: Str) -> Result[Int, Error] {
  let expected = events(reference)?
  let actual = events(candidate)?
  guard expected.len() == actual.len() else { fail "different event counts" }
  for left in expected {
    var found = false
    for right in actual {
      if left.case == right.case {
        found = true
        guard left.message == right.message else { fail "message changed" }
        for other in expected {
          for peer in actual {
            if other.case == peer.case {
              let same_reference_group = left.group == other.group
              let same_candidate_group = right.group == peer.group
              guard same_reference_group == same_candidate_group else { fail "group partition changed" }
            }
          }
        }
      }
    }
    guard found else { fail "missing case" }
  }
  expected.len()
}
