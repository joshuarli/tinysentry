use upstream

test canonical_runtime_names_preserve_digests {
  let digest = bytes.from_text("fixture").sha256().hex()
  let suffix = f"@sha256:{digest}"
  assert upstream.canonical("postgres" + suffix)? == "docker.io/library/postgres" + suffix
  assert upstream.canonical("vendor/service:1" + suffix)? == "docker.io/vendor/service" + suffix
  assert upstream.canonical("registry.example.org/public/service:2" + suffix)? == "registry.example.org/public/service" + suffix
  assert upstream.canonical("postgres:latest") is Err(_)
  assert upstream.canonical("a@sha256:abcd") is Err(_)
  let pins = upstream.images()?
  assert set.from(pins).len() == 15
}

test upstream_load_refuses_invalid_and_corrupt_archives_before_docker { |ctx|
  let root = test.temp_dir(ctx, name: "offline")?
  let launcher = p"scripts/xsh/run".resolve()?
  let script = p"scripts/reference/images.xsh".resolve()?
  let errors = p"oci/errors.json".read_text()?
  let full = p"oci/full.json".read_text()?
  cd (root) {
    run mkdir -p oci .work/tmp/offline
    p"oci/errors.json".write(errors)
    p"oci/full.json".write(full)
    let digest = bytes.from_text("fixture").sha256().hex()
    fp".work/tmp/offline/{digest}.tar".write("corrupt")
    for value in ["../bad", digest] {
      let result = env ({TINYSENTRY_UPSTREAM: value}) {
        run.capture --text sh $launcher $script load-upstream
      }?
      assert !result.status.ok
      let expected = if value == digest { "upstream archive checksum mismatch" } else { "expected the upstream archive SHA-256" }
      assert expected in result.stderr
    }
  }?
}
