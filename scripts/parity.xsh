##! Observable grouping for the four synthetic errors, in SDK submission order.

## The Python pair must coalesce and both controls must form distinct issues.
export pure grouped(groups: List[Str]) -> Bool {
  groups.len() == 4 and groups[0] == groups[1] and set.from(groups).len() == 3
}
