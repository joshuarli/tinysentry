use seed

test database_seed_rejects_corruption_and_stale_runtime { |ctx|
  let root = test.temp_dir(ctx, name: "seed")?
  let runtime = seed.identity(["source", "web-v1", "postgres-v1"])
  let changed = seed.identity(["source", "web-v2", "postgres-v1"])
  assert runtime != changed
  let digest = bytes.from_text("fixture").sha256().hex()
  let dump = fp"{root}/{digest}.dump"
  let index = fp"{root}/{runtime}.dump.sha256"
  dump.write("fixture")
  index.write(digest + "\n")
  assert seed.verified(root, runtime, "dump")? == dump
  assert seed.verified(root, changed, "dump") is Err(_)
  assert seed.verified(root, runtime, "zip") is Err(_)
  fp"{root}/{runtime}.zip.sha256".write(digest + "\n")
  fp"{root}/{digest}.zip".write("fixture")
  assert seed.verified(root, runtime, "zip")? == fp"{root}/{digest}.zip"
  fp"{root}/{digest}.zip".write("damaged")
  assert seed.verified(root, runtime, "zip") is Err(_)
  dump.write("damaged")
  assert seed.verified(root, runtime, "dump") is Err(_)
  index.write("../bad")
  assert seed.verified(root, runtime, "dump") is Err(_)
}

test runtime_load_refuses_invalid_and_corrupt_archives_before_docker { |ctx|
  let root = test.temp_dir(ctx, name: "images")?
  let launcher = p"scripts/xsh/run".resolve()?
  let script = p"scripts/reference/images.xsh".resolve()?
  let overlay = p"oci/errors.json".read_text()?
  cd (root) {
    run mkdir -p oci .work/tmp/pg-seeds
    p"oci/errors.json".write(overlay)
    let digest = bytes.from_text("fixture").sha256().hex()
    fp".work/tmp/pg-seeds/{digest}.tar".write("corrupt")
    for value in ["../bad", digest] {
      let result = env ({TINYSENTRY_RUNTIME: value}) {
        run.capture --text sh $launcher $script load
      }?
      assert !result.status.ok
      let expected = if value == digest { "runtime archive checksum mismatch" } else { "expected the runtime archive SHA-256" }
      assert expected in result.stderr
    }
  }?
}
