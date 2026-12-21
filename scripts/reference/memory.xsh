use consumers
use rollup

proc metric(lines: List[Str], key: Str) -> Result[Int, Error] {
  let values = [line for line in lines if line.starts_with(key)]
  guard values.len() == 1 else { fail f"missing or duplicate {key}" }
  Ok(values[0][key.byte_len()..].trim() as Int)
}

proc sample(selection: List[Str], attribution: Bool) {
  let project = selection[0]
  guard project in ["tinysentry", "sentry-self-hosted"] else { fail "unknown Compose project" }
  let parent = env.get_or("TINYSENTRY_SLICE", "system.slice")?
  guard parent in ["system.slice", "tinysentry.slice"] else { fail "unsupported Docker cgroup parent" }
  let selector = f"label=com.docker.compose.project={project}"
  let format = "{{.ID}} {{.Label \"com.docker.compose.service\"}}"
  let rows = (run.text docker --host "unix:///var/run/docker.sock" ps --filter $selector --no-trunc --format $format).trim().lines()
  let compact = selection == ["tinysentry", "compact"]
  let shared = compact or selection == ["tinysentry", "prefork"]
  if shared {
    let profile = json.decode(p"reference/compose/feature-complete.json".read_text()?)?
    let expected = consumers.topology(profile, compact)?
    let names = [row.split(" ")[1] for row in rows]
    let id = (run.text docker --host "unix:///var/run/docker.sock" ps --no-trunc -q --filter $selector --filter "label=tinysentry.prefork=true" --filter "health=healthy").trim()
    guard f"{id} events-consumer" in rows and set.from(names) == set.from(expected) else {
      fail "unexpected shared consumer topology"
    }
    if compact {
      let snuba_id = (run.text docker --host "unix:///var/run/docker.sock" ps --no-trunc -q --filter $selector --filter "label=tinysentry.snuba=shared" --filter "health=healthy").trim()
      guard f"{snuba_id} snuba-errors-consumer" in rows else { fail "missing healthy Snuba group" }
    }
  } else {
    guard selection.len() == 1 and (rows.len() == 28 or rows.len() == 53) else { fail "unexpected running container count" }
  }
  var processes = 0
  var pss_kib = 0
  var cgroup_bytes = 0
  let services = collect {
    for row in rows {
      let fields = row.split(" ")
      guard fields.len() == 2 and rx"^[a-f0-9]{64}$".matches(fields[0]) and rx"^[a-z0-9-]+$".matches(fields[1]) else {
        fail "unexpected container or service"
      }
      let dir = fp"/sys/fs/cgroup/{parent}/docker-{fields[0]}.scope"
      let memory = fp"{dir}/memory.current".read_text()?.trim() as Int
      let cpu = metric(fp"{dir}/cpu.stat".read_lines()?, "usage_usec ")?
      let pids = fp"{dir}/cgroup.procs".read_lines()?
      guard !pids.is_empty() else { fail f"empty cgroup {fields[1]}" }
      var total = 0
      let programs = collect {
        for pid in pids {
          let exe = fp"/proc/{pid}/exe".readlink()?.name()
          let stats = fp"/proc/{pid}/smaps_rollup".read_lines()?
          let memory_fields = rollup.parse(stats)?
          let status = fp"/proc/{pid}/status".read_lines()?
          let switches = metric(status, "voluntary_ctxt_switches:")?
          let threads = metric(status, "Threads:")?
          total += memory_fields.pss_kib
          yield {executable: exe, pss_kib: memory_fields.pss_kib, anon_kib: memory_fields.anon_kib,
                 file_kib: memory_fields.file_kib, shmem_kib: memory_fields.shmem_kib,
                 private_dirty_kib: memory_fields.private_dirty_kib, private_clean_kib: memory_fields.private_clean_kib,
                 threads: threads, leader_voluntary_switches: switches}
        }
      }
      processes += pids.len()
      pss_kib += total
      cgroup_bytes += memory
      let service = if shared and fields[1] == "events-consumer" {
        "shared-consumers"
      } else if compact and fields[1] == "snuba-errors-consumer" { "shared-snuba" } else { fields[1] }
      yield {service: service, pss_kib: total, cgroup_bytes: memory, cpu_usec: cpu, programs: programs}
    }
  }
  guard set.from([s.service for s in services]).len() == rows.len() else { fail "duplicate service" }
  if attribution {
    let runtime = rollup.runtime(p"/sys/fs/cgroup/system.slice", p"/proc", rows.len())?
    let available = rollup.kib(p"/proc/meminfo".read_lines()?, "MemAvailable")?
    print (json.encode({project: project, containers: rows.len(), processes: processes, pss_kib: pss_kib,
      cgroup_bytes: cgroup_bytes, services: services, runtime: runtime, available_kib: available})?)
    return
  }
  print (json.encode({project: project, containers: rows.len(), processes: processes, pss_kib: pss_kib, cgroup_bytes: cgroup_bytes, services: services})?)
}

let attribution = !args.is_empty() and args[0] == "--runtime"
let selection = if attribution { args[1..] } else { args }
exit 2 unless selection.len() == 1 or selection == ["tinysentry", "prefork"] or selection == ["tinysentry", "compact"]
sample(selection, attribution)
