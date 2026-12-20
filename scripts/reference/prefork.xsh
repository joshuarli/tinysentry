##! Prepare the shared Sentry runtime in an initialized disposable full guest.
use consumers

proc main() {
  let root = p".work/tmp/tinysentry"
  guard fp"{root}/.initialized".read_text()? == "feature-complete\n" else { fail "requires a full instance" }
  let running = run.text docker --host "unix:///var/run/docker.sock" ps -q --filter "label=com.docker.compose.project=tinysentry"
  guard running.trim().is_empty() else { fail "stop the full instance before preparing shared consumers" }
  let profile = json.decode(p"reference/compose/feature-complete.json".read_text()?)?
  let commands = consumers.commands(profile)?
  let manifest = fp"{root}/consumers.json"
  let snuba = fp"{root}/snuba-commands.json"
  snuba.write_atomic(json.encode(consumers.snuba(profile)?)?)
  run chmod 644 $snuba
  let initializer = fp"{root}/initializer.py"
  let file = fs.temp_sibling(initializer)?
  defer file.remove()
  let socket = ["--host", "unix:///var/run/docker.sock"]
  let base = json.decode(p"oci/errors.json".read_text()?)?
  let image = json.get(base, ["services", "web", "image"], "").require(Str)?
  let id = (run.text docker @socket create --network none --pull never $image).trim()
  guard rx"^[0-9a-f]{64}$".matches(id) else { fail "unexpected temporary container ID" }
  let copied = run.capture --text docker @socket cp f"{id}:/usr/src/sentry/src/sentry/runner/initializer.py" $file
  run docker @socket rm -v $id
  guard copied.status.ok else { fail "unable to extract the Sentry initializer" }
  guard hash.digest_file(file, "sha256")?.hex() == "2578101cfb8c6c65e114b1c5a4c28814261dda50e52a811154809019f94f078d" else {
    fail "unexpected Sentry initializer"
  }
  run patch -f -F 0 -i patches/sentry/prefork.patch $file
  initializer.write_atomic(file.read_text()?)
  manifest.write_atomic(json.encode(commands)?)
  run chmod 644 $initializer $manifest
}

main()
