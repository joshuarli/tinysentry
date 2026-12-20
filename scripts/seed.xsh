##! Local PostgreSQL and ClickHouse migration cache. Only invoke during fresh full initialization.

## Bind the seed to the exact ordered configuration and image digests.
export pure identity(inputs: List[Str]) -> Str {
  bytes.from_text(inputs.join("\n")).sha256().hex()
}

proc runtime_id() -> Result[Str, Error] {
  let inputs = collect {
    for path in [p"reference/pins.json", p"oci/errors.json", p"oci/full.json",
                 p"oci/startup.json", p"scripts/startup.xsh", p"scripts/seed.xsh", p"scripts/reference/runtime.xsh"] {
      yield hash.digest_file(path, "sha256")?.hex()
    }
  }
  let images = run.text docker --host "unix:///var/run/docker.sock" image inspect --format "{{.Id}}" "tinysentry-web:26.12.1" "tinysentry-clickhouse:26.12.1" "tinysentry-cleanup:26.12.1"
  Ok(identity([@inputs, images.trim()]))
}

## Return an intact local dump for this runtime, failing on any mismatch.
export proc verified(directory: Path, runtime: Str, kind: Str) -> Result[Path, Error] {
  guard kind in ["dump", "zip"] else { fail "unknown seed format" }
  let digest = fp"{directory}/{runtime}.{kind}.sha256".read_text()?.trim()
  guard rx"^[0-9a-f]{64}$".matches(digest) else { fail "invalid database seed digest" }
  let file = fp"{directory}/{digest}.{kind}"
  guard hash.digest_file(file, "sha256")?.hex() == digest else { fail "database seed checksum mismatch" }
  Ok(file)
}

proc build(dc: List[Str], directory: Path, runtime: Str) {
  let source = p".work/tmp/tinysentry/sentry/sentry.conf.example.py".read_text()?
  guard "\"NAME\": \"postgres\"" in source and "\"HOST\": \"pgbouncer\"" in source else { fail "unexpected upstream database configuration" }
  let config = fp"{directory}/seed.conf.py"
  config.write(source.replace("\"NAME\": \"postgres\"", with: "\"NAME\": \"tinysentry_seed\"").replace("\"HOST\": \"pgbouncer\"", with: "\"HOST\": \"postgres\""))
  defer config.remove()
  run chmod 644 $config
  let mount = f"{config.resolve()?}:/etc/sentry/sentry.conf.py:ro"
  run docker @dc exec -T postgres createdb -U postgres tinysentry_seed
  run docker @dc run --rm --pull never -T -v $mount web upgrade --noinput --no-repair --no-post-upgrade
  let query = "SELECT EXISTS(SELECT FROM django_migrations) AND NOT EXISTS(SELECT FROM sentry_projectkey) AND NOT EXISTS(SELECT FROM sentry_project) AND NOT EXISTS(SELECT FROM auth_user)"
  let result = run.text docker @dc exec -T postgres psql -XAt -U postgres -d tinysentry_seed -c $query
  guard result.trim() == "t" else { fail "expected migrated database without users, projects or keys" }
  run docker @dc exec -T postgres pg_dump -U postgres -Fc --file=/seed.dump tinysentry_seed
  let partial = fs.temp_sibling(fp"{directory}/seed.dump")?
  run docker @dc cp "postgres:/seed.dump" $partial
  run docker @dc exec -T postgres rm /seed.dump
  run docker @dc exec -T postgres dropdb -U postgres tinysentry_seed
  publish(directory, runtime, partial, "dump")
}

proc publish(directory: Path, runtime: Str, partial: Path, kind: Str) {
  let digest = hash.digest_file(partial, "sha256")?.hex()
  partial.rename(to: fp"{directory}/{digest}.{kind}")
  fp"{directory}/{runtime}.{kind}.sha256".write_atomic(digest + "\n")
}

## Refuse incompatible caches before creating any volumes.
export proc check() {
  let runtime = runtime_id()?
  for kind in ["dump", "zip"] {
    let _ = verified(p".work/tmp/pg-seeds", runtime, kind)?
  }
}

## Bootstrap an empty target from a new or previously verified migration cache.
export proc restore(dc: List[Str], create: Bool) {
  let directory = p".work/tmp/pg-seeds"
  let runtime = runtime_id()?
  if create {
    build(dc, directory, runtime)
  }
  let dump = verified(directory, runtime, "dump")?
  let tables = run.text docker @dc exec -T postgres psql -XAt -U postgres -d postgres -c "SELECT count(*) FROM pg_tables WHERE schemaname='public'"
  guard tables.trim() == "0" else { fail "target database is not empty" }
  run docker @dc cp $dump "postgres:/restore.dump"
  run docker @dc exec -T postgres pg_restore -U postgres -d postgres --single-transaction --exit-on-error /restore.dump
  run docker @dc exec -T postgres rm /restore.dump
  print --flush f"restored PostgreSQL migrations from {dump.name()}"
}

proc check_clickhouse(dc: List[Str]) {
  let query = "SELECT (SELECT count() FROM system.tables WHERE database='default'), (SELECT count() FROM default.migrations_local FINAL), (SELECT sum(total_rows) FROM system.tables WHERE database='default' AND name!='migrations_local')"
  let result = run.text docker @dc exec -T clickhouse clickhouse-client --query $query
  guard result.trim() == "49\t234\t0" else { fail "unexpected pinned Snuba schema or nonempty data tables" }
}

## Capture only the newly migrated, unused database before starting consumers.
export proc capture_clickhouse(dc: List[Str]) {
  let directory = p".work/tmp/pg-seeds"
  run mkdir -m 700 $directory
  check_clickhouse(dc)
  run docker @dc exec -T clickhouse clickhouse-client --query "BACKUP DATABASE default TO File('snuba.zip')"
  let partial = fs.temp_sibling(fp"{directory}/snuba.zip")?
  run docker @dc cp "clickhouse:/var/lib/clickhouse/backups/snuba.zip" $partial
  run docker @dc exec -T --user 0 clickhouse rm /var/lib/clickhouse/backups/snuba.zip
  publish(directory, runtime_id()?, partial, "zip")
}

## Restore into an empty database and leave topic creation to Snuba bootstrap.
export proc restore_clickhouse(dc: List[Str]) {
  let archive = runtime_id()? |> verified(p".work/tmp/pg-seeds", _, "zip")?
  run docker @dc up --wait --wait-timeout 180 --pull never --no-build clickhouse
  let tables = run.text docker @dc exec -T clickhouse clickhouse-client --query "SELECT count() FROM system.tables WHERE database='default'"
  guard tables.trim() == "0" else { fail "target ClickHouse database is not empty" }
  run docker @dc exec -T --user clickhouse clickhouse mkdir -p /var/lib/clickhouse/backups
  run docker @dc cp $archive "clickhouse:/var/lib/clickhouse/backups/snuba.zip"
  run docker @dc exec -T --user 0 clickhouse chown "clickhouse:clickhouse" /var/lib/clickhouse/backups/snuba.zip
  run docker @dc exec -T clickhouse clickhouse-client --query "RESTORE DATABASE default FROM File('snuba.zip')"
  run docker @dc exec -T --user 0 clickhouse rm /var/lib/clickhouse/backups/snuba.zip
  check_clickhouse(dc)
  print --flush f"restored ClickHouse migrations from {archive.name()}"
}
