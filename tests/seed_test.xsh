use seed

test database_seed_rejects_corruption_and_stale_runtime { |ctx|
  let root = test.temp_dir(ctx, name: "seed")?
  let runtime = seed.identity(["source", "web-v1", "postgres-v1"])
  let changed = seed.identity(["source", "web-v2", "postgres-v1"])
  assert runtime != changed
  let digest = bytes.from_text("fixture").sha256().hex()
  let dump = fp"{root}/{digest}.dump"
  let index = fp"{root}/{runtime}.sha256"
  dump.write("fixture")
  index.write(digest + "\n")
  assert seed.verified(root, runtime)? == dump
  assert seed.verified(root, changed) is Err(_)
  dump.write("damaged")
  assert seed.verified(root, runtime) is Err(_)
  index.write("../bad")
  assert seed.verified(root, runtime) is Err(_)
}
