use budget

test full_guest_checks_physical_memory_and_oom_deltas {
  let mem = ["MemTotal: 12582912 kB", "MemAvailable: 123 kB", "SwapTotal: 0 kB"]
  let start = budget.sample(mem, ["oom_kill 2"], 12)?
  assert budget.stable(start, start)
  assert !budget.stable(start, budget.sample(mem, ["oom_kill 3"], 12)?)
  assert !budget.stable(start, budget.sample(["MemTotal: 8388608 kB", mem[1], mem[2]], ["oom_kill 2"], 8)?)
  assert budget.sample(mem, ["oom_kill 0"], 8) is Err(_)
  assert budget.sample([mem[0], mem[1], "SwapTotal: 1 kB"], ["oom_kill 0"], 12) is Err(_)
  assert budget.sample(mem, ["oom_kill 0"], 16) is Err(_)
  assert budget.sample(mem, [], 12) is Err(_)
  assert budget.sample(mem, ["oom_kill 1", "oom_kill 1"], 12) is Err(_)
}

test recovered_crashes_do_not_pass_the_guest_gate {
  let id = bytes.from_text("fixture").sha256().hex()
  let prefix = f"snuba-api {id} "
  assert budget.ready(prefix + "running false 0 healthy", true)
  assert budget.ready(prefix + "running false 0 none", false)
  assert !budget.ready(prefix + "running false 0 none", true)
  for state in ["running false 1 healthy", "running true 0 healthy", "exited false 0 none",
                "running false 0 unhealthy", "running false 0 starting"] {
    assert !budget.ready(prefix + state, false)
  }
}
