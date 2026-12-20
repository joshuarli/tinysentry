##! Local Taskbroker SQLite receipts on the dedicated Docker guest.

## Only the pinned Taskbroker data volume is eligible for the overlay.
export proc database() -> Result[Path, Error] {
  let format = "{{range .Mounts}}{{if eq .Destination \"/opt/sqlite\"}}{{.Name}} {{.Source}}{{end}}{{end}}"
  let mount = (run.text docker --host unix:///var/run/docker.sock inspect --format $format tinysentry-taskbroker-1).trim().split(" ")
  guard mount.len() == 2 and mount[0] == "tinysentry_sentry-taskbroker" and mount[1].ends_with("/tinysentry_sentry-taskbroker/_data") else {
    fail "expected the local Taskbroker volume"
  }
  Ok(fp"{mount[1]}/taskbroker-activations.sqlite")
}

## Use an existing database only. Never initialize a missing or newer Taskbroker store.
export proc configure(db: Path, patch: Path) {
  let schema = "SELECT version,success FROM _sqlx_migrations ORDER BY version;"
  let version = run.text sqlite3 -init /dev/null -batch -bail -nofollow -readonly $db ".timeout 5000" $schema
  guard version.trim().lines() == [f"{i}|1" for i in range(1, 8)] else { fail "unexpected Taskbroker SQLite migrations" }
  let sql = patch.read_text()?
  run sqlite3 -init /dev/null -batch -bail -nofollow $db ".timeout 5000" "PRAGMA trusted_schema=OFF;" $sql
}

## Limit evidence to the dedicated trial's single-partition taskworker range.
export proc verify(first: Int, end: Int, expected: Int) {
  let db = database()?
  let query = f"SELECT count(*),count(DISTINCT id),coalesce(sum(replays),0) FROM tinysentry_receipts WHERE partition=0 AND offset>={first} AND offset<{end}"
  let base = ["-init", "/dev/null", "-batch", "-bail", "-nofollow", "-readonly", f"{db}", ".timeout 5000"]
  var saves: Map[Int] = {}
  for task in ["save_event", "save_event_transaction"] {
    let row = (run.text sqlite3 @base f"{query} AND taskname='sentry.tasks.store.{task}'").trim()
    let values = row.split("|")
    guard values.len() == 3 and values[0] == f"{expected}" and values[1] == values[0] else { fail f"unexpected retirement counts for {task}: {row}" }
    saves = saves.set(task, values[2] as Int)
  }
  print --flush (json.encode({suppressed_save_replays: saves})?)
  let probe = p"tests/fixtures/worker_retry.py".read_text()?
  run --timeout=90s docker --host unix:///var/run/docker.sock exec tinysentry-taskworker-1 python -B -c $probe
  let retries = f"SELECT count(*),count(DISTINCT id) FROM tinysentry_receipts WHERE partition=0 AND offset>={end} AND taskname='examples.retry_state'"
  for _ in range(30) {
    let result = run.text sqlite3 @base $retries
    if result.trim() == "2|2" {
      print "worker completed both attempts with distinct activation IDs"
      return
    }
    time.sleep(500ms)
  }
  fail "missing retry receipts"
}
