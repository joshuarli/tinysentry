##! Linux procfs reports proportional memory and private pages in KiB.

## Proportional and private memory for one process in KiB.
export type Memory = {pss_kib: Int, anon_kib: Int, file_kib: Int, shmem_kib: Int, private_dirty_kib: Int, private_clean_kib: Int}

## Read one named KiB field from Linux meminfo or smaps_rollup.
export proc kib(rows: List[Str], field: Str) -> Result[Int, Error] {
  let prefix = field + ":"
  let matches = [row for row in rows if row.starts_with(prefix)]
  guard matches.len() == 1 and matches[0].ends_with(" kB") else { fail f"missing, duplicate or invalid {field}" }
  let raw = matches[0][prefix.byte_len()..matches[0].byte_len() - 3].trim()
  guard rx"^[0-9]+$".matches(raw) else { fail f"invalid {field} amount" }
  Ok(raw as Int)
}

## Parse a single smaps_rollup read. Private memory overlaps the PSS categories.
export proc parse(rows: List[Str]) -> Result[Memory, Error] {
  let total = kib(rows, "Pss")?
  let anon = kib(rows, "Pss_Anon")?
  let file = kib(rows, "Pss_File")?
  let shared = kib(rows, "Pss_Shmem")?
  let dirty = kib(rows, "Private_Dirty")?
  let clean = kib(rows, "Private_Clean")?
  let sum = anon + file + shared
  guard sum <= total and total <= sum + 2 else { fail "inconsistent proportional memory" }
  Ok({pss_kib: total, anon_kib: anon, file_kib: file, shmem_kib: shared, private_dirty_kib: dirty, private_clean_kib: clean})
}

## PSS of the two daemon units on a dedicated systemd Docker guest.
export type Runtime = {dockerd_kib: Int, containerd_kib: Int, shims_kib: Int, shims: Int}

## Keep daemon and shim costs outside the application process totals.
export proc runtime(cgroups: Path, procfs: Path, expected: Int) -> Result[Runtime, Error] {
  var docker = []
  var containerd = []
  var shims = 0
  var shim_pss = 0
  var seen = []
  for unit in ["docker", "containerd"] {
    for pid in fp"{cgroups}/{unit}.service/cgroup.procs".read_lines()? {
      guard rx"^[1-9][0-9]*$".matches(pid) and pid not in seen else { fail "invalid or repeated runtime PID" }
      seen += [pid]
      let exe = fp"{procfs}/{pid}/exe".readlink()?.name()
      let pss = kib(fp"{procfs}/{pid}/smaps_rollup".read_lines()?, "Pss")?
      if exe == "dockerd" {
        docker += [pss]
      } else if exe == "containerd" {
        containerd += [pss]
      } else if exe == "containerd-shim-runc-v2" {
        shims += 1
        shim_pss += pss
      } else {
        fail f"unexpected runtime executable {exe}"
      }
    }
  }
  guard docker.len() == 1 and containerd.len() == 1 and shims == expected else { fail "incomplete runtime sample" }
  Ok({dockerd_kib: docker[0], containerd_kib: containerd[0], shims_kib: shim_pss, shims: shims})
}
