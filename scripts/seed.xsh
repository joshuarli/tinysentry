##! Local PostgreSQL migration cache. Only invoke during fresh full initialization.

## Bind the seed to the exact ordered configuration and image digests.
export pure identity(inputs: List[Str]) -> Str {
  bytes.from_text(inputs.join("\n")).sha256().hex()
}

proc runtime_id() -> Result[Str, Error] {
  let inputs = collect {
    for path in [p"reference/pins.json", p"oci/errors.json", p"oci/full.json", p"scripts/seed.xsh", p"scripts/reference/runtime.xsh"] {
      yield hash.digest_file(path, "sha256")?.hex()
    }
  }
  let images = run.text docker --host "unix:///var/run/docker.sock" image inspect --format "{{.Id}}" "tinysentry-web:26.12.1" "tinysentry-clickhouse:26.12.1" "tinysentry-cleanup:26.12.1"
  Ok(identity([@inputs, images.trim()]))
}

## Return an intact local dump for this runtime, failing on any mismatch.
export proc verified(directory: Path, runtime: Str) -> Result[Path, Error] {
  let digest = fp"{directory}/{runtime}.sha256".read_text()?.trim()
  guard rx"^[0-9a-f]{64}$".matches(digest) else { fail "invalid database seed digest" }
  let file = fp"{directory}/{digest}.dump"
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
  let digest = hash.digest_file(partial, "sha256")?.hex()
  partial.rename(to: fp"{directory}/{digest}.dump")
  fp"{directory}/{runtime}.sha256".write_atomic(digest + "\n")
}

## Refuse incompatible caches before creating any volumes.
export proc check() {
  let _ = runtime_id()? |> verified(p".work/tmp/pg-seeds", _)?
}

## Bootstrap an empty target from a new or previously verified migration cache.
export proc restore(dc: List[Str], create: Bool) {
  let directory = p".work/tmp/pg-seeds"
  let runtime = runtime_id()?
  if create {
    run mkdir -m 700 $directory
    build(dc, directory, runtime)
  }
  let dump = verified(directory, runtime)?
  let tables = run.text docker @dc exec -T postgres psql -XAt -U postgres -d postgres -c "SELECT count(*) FROM pg_tables WHERE schemaname='public'"
  guard tables.trim() == "0" else { fail "target database is not empty" }
  run docker @dc cp $dump "postgres:/restore.dump"
  run docker @dc exec -T postgres pg_restore -U postgres -d postgres --single-transaction --exit-on-error /restore.dump
  run docker @dc exec -T postgres rm /restore.dump
  print --flush f"restored PostgreSQL migrations from {dump.name()}"
}
