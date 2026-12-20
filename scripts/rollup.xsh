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
