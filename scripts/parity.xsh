##! Observable grouping for the four synthetic errors, in SDK submission order.

## The Python pair must coalesce and both controls must form distinct issues.
export pure grouped(groups: List[Str]) -> Bool {
  groups.len() == 4 and groups[0] == groups[1] and set.from(groups).len() == 3
}

## Both normal completion and SIGTERM occur on a successful candidate stop.
export pure stopped(line: Str) -> Bool {
  rx"^[a-z0-9-]+ exited (0|143)$".matches(line)
}

## Match each compact service to a single clean exit, including both worker services.
export proc shutdown(expected: List[Str], rows: List[Str]) {
  var seen = []
  for row in rows {
    let name = row.split(" ")[0]
    guard name in expected and name not in seen and stopped(row) else { fail f"unexpected shutdown: {row}" }
    seen = [@seen, name]
  }
  for name in expected {
    guard name in seen else { fail f"missing shutdown status for {name}" }
  }
}
