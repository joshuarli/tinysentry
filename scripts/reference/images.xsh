##! Archive local builds separately from the PostgreSQL dump and instance state.
use seed

proc main() {
  let docker = ["--host", "unix:///var/run/docker.sock", "image"]
  let overlay = json.decode(p"oci/errors.json".read_text()?)?
  let images = collect {
    for name in ["web", "clickhouse", "sentry-cleanup"] {
      let image = json.get(overlay, ["services", name, "image"], "").require(Str)?
      guard image.starts_with("tinysentry-") else { fail "expected a local image" }
      yield image
    }
  }
  let directory = p".work/tmp/pg-seeds"
  if args == ["pack"] {
    seed.check()
    let file = fs.temp_sibling(fp"{directory}/images.tar")?
    run --timeout=1200s docker @docker save --output $file @images
    let digest = hash.digest_file(file, "sha256")?.hex()
    file.rename(to: fp"{directory}/{digest}.tar")
    print f"runtime archive {digest}.tar"
  } else if args == ["load"] {
    let digest = e"TINYSENTRY_RUNTIME"?
    guard rx"^[0-9a-f]{64}$".matches(digest) else { fail "expected the runtime archive SHA-256" }
    let file = fp"{directory}/{digest}.tar"
    guard hash.digest_file(file, "sha256")?.hex() == digest else { fail "runtime archive checksum mismatch" }
    for image in images {
      let existing = run.text docker @docker ls --quiet $image
      guard existing.trim().is_empty() else { fail f"refusing to replace {image}" }
    }
    run --timeout=1200s docker @docker load --input $file
    seed.check()
  } else {
    fail "expected pack or load"
  }
}

main()
