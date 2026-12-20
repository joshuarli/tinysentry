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
  let initializer = fp"{root}/initializer.py"
  let file = fs.temp_sibling(initializer)?
  defer file.remove()
  run docker --host "unix:///var/run/docker.sock" cp "tinysentry-web-1:/usr/src/sentry/src/sentry/runner/initializer.py" $file
  guard hash.digest_file(file, "sha256")?.hex() == "2578101cfb8c6c65e114b1c5a4c28814261dda50e52a811154809019f94f078d" else {
    fail "unexpected Sentry initializer"
  }
  run patch -f -F 0 -i patches/sentry/prefork.patch $file
  initializer.write_atomic(file.read_text()?)
  manifest.write_atomic(json.encode(commands)?)
  run chmod 644 $initializer $manifest
}

main()
