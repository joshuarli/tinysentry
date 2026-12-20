proc sample(project: Str) {
  guard project in ["tinysentry", "sentry-self-hosted"] else { fail "unknown Compose project" }
  let selector = f"label=com.docker.compose.project={project}"
  let ids = (run.text docker --host "unix:///var/run/docker.sock" ps --filter $selector --no-trunc -q).trim().lines()
  guard ids.len() == 28 or (project == "sentry-self-hosted" and ids.len() == 53) else {
    fail "unexpected running container count"
  }
  var processes = 0
  var pss_kib = 0
  var cgroup_bytes = 0
  for id in ids {
    guard rx"^[a-f0-9]{64}$".matches(id) else { fail "invalid container ID" }
    let dir = fp"/sys/fs/cgroup/system.slice/docker-{id}.scope"
    let current = fp"{dir}/memory.current".read_text()?.trim()
    cgroup_bytes += current as Int
    let pids = fp"{dir}/cgroup.procs".read_lines()?
    guard !pids.is_empty() else { fail f"empty cgroup {id}" }
    for pid in pids {
      let stats = fp"/proc/{pid}/smaps_rollup".read_lines()?
      let pss = [line for line in stats if line.starts_with("Pss:")]
      guard pss.len() == 1 and pss[0].ends_with(" kB") else { fail "missing Pss in smaps_rollup" }
      pss_kib += pss[0][4..pss[0].byte_len() - 3].trim() as Int
      processes += 1
    }
  }
  print (json.encode({project: project, containers: ids.len(), processes: processes, pss_kib: pss_kib, cgroup_bytes: cgroup_bytes})?)
}

exit 2 unless args.len() == 1
sample(args[0])
