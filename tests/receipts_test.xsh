use receipts

test retirement_blocks_only_identical_redelivery { |ctx|
  let root = test.temp_dir(ctx, name: "receipts")?
  let db = fp"{root}/store.sqlite"
  let patch = p"patches/taskbroker/receipts.sql"
  run sqlite3 $db "CREATE TABLE _sqlx_migrations(version INTEGER PRIMARY KEY, success INTEGER); INSERT INTO _sqlx_migrations VALUES(1,1),(2,1),(3,1),(4,1),(5,1),(6,1); CREATE TABLE inflight_taskactivations(id TEXT PRIMARY KEY, partition INTEGER, offset INTEGER, taskname TEXT, status TEXT);"
  assert receipts.configure(db, patch) is Err(_)
  run sqlite3 $db "INSERT INTO _sqlx_migrations VALUES(7,1);"
  receipts.configure(db, patch)
  let insert = "INSERT INTO inflight_taskactivations VALUES "
  let first = "('a',0,11,'save','Processing')"
  let done = "DELETE FROM inflight_taskactivations WHERE id='a';"
  run sqlite3 $db f"{insert}{first}"
  run sqlite3 $db "BEGIN; DELETE FROM inflight_taskactivations;"
  let snapshot = "SELECT count(*) FROM inflight_taskactivations; SELECT count(*) FROM tinysentry_receipts;"
  assert (run.text sqlite3 $db $snapshot).trim() == "1\n0"
  run sqlite3 $db "CREATE TRIGGER inject BEFORE INSERT ON tinysentry_receipts BEGIN SELECT RAISE(ABORT,'injected receipt failure'); END;"
  let failed = run.capture --text sqlite3 -bail $db $done
  assert !failed.status.ok and "injected receipt failure" in failed.stderr
  assert (run.text sqlite3 $db $snapshot).trim() == "1\n0"
  run sqlite3 $db "DROP TRIGGER inject; UPDATE inflight_taskactivations SET status='Unknown';"
  let unknown = run.capture --text sqlite3 -bail $db $done
  assert !unknown.status.ok and "unexpected Taskbroker retirement status" in unknown.stderr
  run sqlite3 $db "UPDATE inflight_taskactivations SET status='Processing';" $done
  receipts.configure(db, patch)
  let batch = insert + "('b',0,12,'save','Processing')," + first + ",('c',0,13,'save','Pending') ON CONFLICT(id) DO NOTHING;"
  run sqlite3 $db $batch
  assert (run.text sqlite3 $db "SELECT id FROM inflight_taskactivations ORDER BY id; SELECT replays FROM tinysentry_receipts;").trim() == "b\nc\n1"
  run sqlite3 $db "UPDATE inflight_taskactivations SET status='Pending' WHERE id='b'; DELETE FROM inflight_taskactivations;"
  run sqlite3 $db "INSERT INTO inflight_taskactivations VALUES ('a',0,11,'process','Pending');"
  assert (run.text sqlite3 $db $snapshot).trim() == "1\n1"
  run sqlite3 $db $done
  let attempts = insert + "('a',0,14,'save','Processing'),('retry',0,11,'save','Processing');"
  run sqlite3 $db $attempts
  assert (run.text sqlite3 $db $snapshot).trim() == "2\n1"
  receipts.configure(db, p"patches/taskbroker/remove-receipts.sql")
  run sqlite3 $db $done
  run sqlite3 $db f"{insert}{first}"
  assert (run.text sqlite3 $db "SELECT count(*) FROM inflight_taskactivations;").trim() == "2"
}

test receipt_window_expires_without_disabling_redelivery { |ctx|
  let root = test.temp_dir(ctx, name: "window")?
  let db = fp"{root}/store.sqlite"
  let patch = p"patches/taskbroker/receipts.sql".read_text()?
  run sqlite3 $db "CREATE TABLE inflight_taskactivations(id TEXT PRIMARY KEY, partition INTEGER, offset INTEGER, taskname TEXT, status TEXT);" $patch
  let rows = "WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i+1 FROM n WHERE i<65537)"
  let fill = rows + " INSERT INTO inflight_taskactivations SELECT i,0,i,'save','Complete' FROM n;"
  run sqlite3 $db $fill "DELETE FROM inflight_taskactivations;"
  assert (run.text sqlite3 $db "SELECT count(*),min(sequence),max(sequence) FROM tinysentry_receipts;").trim() == "65536|2|65537"
  run sqlite3 $db "INSERT INTO inflight_taskactivations VALUES ('1',0,1,'save','Pending');"
  let different_partition = "INSERT INTO inflight_taskactivations SELECT id,partition+1,offset,taskname,'Pending' FROM tinysentry_receipts WHERE sequence=2;"
  run sqlite3 $db $different_partition
  assert (run.text sqlite3 $db "SELECT count(*) FROM inflight_taskactivations;").trim() == "2"
}
