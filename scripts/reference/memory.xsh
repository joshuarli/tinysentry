proc metric(lines: List[Str], key: Str) -> Result[Int, Error] {
  let values = [line for line in lines if line.starts_with(key)]
  guard values.len() == 1 else { fail f"missing or duplicate {key}" }
  Ok(values[0][key.byte_len()..].trim() as Int)
}

proc sample(project: Str) {
  guard project in ["tinysentry", "sentry-self-hosted"] else { fail "unknown Compose project" }
  let selector = f"label=com.docker.compose.project={project}"
  let format = "{{.ID}} {{.Label \"com.docker.compose.service\"}}"
  let rows = (run.text docker --host "unix:///var/run/docker.sock" ps --filter $selector --no-trunc --format $format).trim().lines()
  guard rows.len() == 28 or rows.len() == 53 else { fail "unexpected running container count" }
  var processes = 0
  var pss_kib = 0
  var cgroup_bytes = 0
  let services = collect {
    for row in rows {
      let fields = row.split(" ")
      guard fields.len() == 2 and rx"^[a-f0-9]{64}$".matches(fields[0]) and rx"^[a-z0-9-]+$".matches(fields[1]) else {
        fail "unexpected container or service"
      }
      let dir = fp"/sys/fs/cgroup/system.slice/docker-{fields[0]}.scope"
      let memory = fp"{dir}/memory.current".read_text()?.trim() as Int
      let cpu = metric(fp"{dir}/cpu.stat".read_lines()?, "usage_usec ")?
      let pids = fp"{dir}/cgroup.procs".read_lines()?
      guard !pids.is_empty() else { fail f"empty cgroup {fields[1]}" }
      var total = 0
      let programs = collect {
        for pid in pids {
          let exe = fp"/proc/{pid}/exe".readlink()?.name()
          let stats = fp"/proc/{pid}/smaps_rollup".read_lines()?
          let pss = [line for line in stats if line.starts_with("Pss:")]
          guard pss.len() == 1 and pss[0].ends_with(" kB") else { fail "missing Pss in smaps_rollup" }
          let value = pss[0][4..pss[0].byte_len() - 3].trim() as Int
          let status = fp"/proc/{pid}/status".read_lines()?
          let switches = metric(status, "voluntary_ctxt_switches:")?
          let threads = metric(status, "Threads:")?
          total += value
          yield {executable: exe, pss_kib: value, threads: threads, leader_voluntary_switches: switches}
        }
      }
      processes += pids.len()
      pss_kib += total
      cgroup_bytes += memory
      yield {service: fields[1], pss_kib: total, cgroup_bytes: memory, cpu_usec: cpu, programs: programs}
    }
  }
  guard set.from([s.service for s in services]).len() == rows.len() else { fail "duplicate service" }
  print (json.encode({project: project, containers: rows.len(), processes: processes, pss_kib: pss_kib, cgroup_bytes: cgroup_bytes, services: services})?)
}

exit 2 unless args.len() == 1
sample(args[0])
