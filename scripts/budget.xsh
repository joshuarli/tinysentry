##! Check the whole disposable Linux guest, including the kernel and daemon.
use rollup

## Kernel counters for one observation during a guest run.
export type Sample = {total_kib: Int, available_kib: Int, oom_kills: Int}

## Reject a larger guest, active swap or invalid kernel counters.
export proc sample(mem: List[Str], vm: List[Str], gib: Int) -> Result[Sample, Error] {
  guard gib in [8, 12] else { fail "expected 8 or 12 GiB" }
  let total = rollup.kib(mem, "MemTotal")?
  let available = rollup.kib(mem, "MemAvailable")?
  guard total > 0 and total <= gib * 1048576 and available <= total else { fail "outside guest budget" }
  guard rollup.kib(mem, "SwapTotal")? == 0 else { fail "disable guest swap before qualification" }
  let counts = [row for row in vm if row.starts_with("oom_kill ")]
  guard counts.len() == 1 and rx"^oom_kill [0-9]+$".matches(counts[0]) else { fail "invalid OOM counter" }
  Ok({total_kib: total, available_kib: available, oom_kills: counts[0].split(" ")[1] as Int})
}

## A recovered crash still fails qualification.
export pure stable(before: Sample, after: Sample) -> Bool {
  before.total_kib == after.total_kib and before.oom_kills == after.oom_kills
}

## Docker inspect fields in service, ID, state, OOM, restart and health order.
export pure ready(line: Str, required: Bool) -> Bool {
  (!required or line.ends_with(" healthy")) and rx"^[a-z0-9-]+ [0-9a-f]{64} running false 0 (healthy|none)$".matches(line)
}
