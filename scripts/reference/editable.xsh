##! Check isolated source edits without rebuilding or writing the runtime images.

proc check(service: Str, module: Str) {
  let docker = ["--host", "unix:///var/run/docker.sock"]
  let profile = json.decode(p"oci/errors.json".read_text()?)?
  let image = json.get(profile, ["services", service, "image"], null).require(Str)?
  let fixture = p"tests/fixtures/editable.py".resolve()?
  let source = fs.temp_sibling(p".work/tmp/iterators.py")?
  defer source.remove()
  run docker @docker cp f"tinysentry-{service}-1:{module}" $source
  let file = source.resolve()?
  let original = file.read_text()?
  guard "yield chunk" in original else { fail "unexpected iterator source" }
  let common = ["run", "--rm", "--pull", "never", "--network", "none", "--read-only",
                "--entrypoint", "python3", "-v", f"{fixture}:/opt/editable.py:ro"]
  let mount = f"{file}:{module}:ro"
  for state in ["original", "edited"] {
    if state == "edited" {
      file.write(original.replace("yield chunk", with: "yield chunk[::-1]"))
    }
    run chmod 644 $file
    run docker @docker @common -v $mount $image -B /opt/editable.py $service $state
  }
  run docker @docker @common $image -B /opt/editable.py $service original
  print f"{service} passed initial, edited and independent image checks"
}

check("web", "/usr/src/sentry/src/sentry/utils/iterators.py")
check("snuba-api", "/usr/src/snuba/snuba/utils/iterators.py")
