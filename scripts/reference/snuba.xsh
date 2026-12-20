##! Prepare the isolated Snuba CLI experiment from the locked image.

use startup

proc main() {
  let root = p".work/tmp/tinysentry"
  guard fp"{root}/.initialized".read_text()? == "feature-complete\n" else { fail "requires a full instance" }
  let base = json.decode(p"oci/errors.json".read_text()?)?
  let image = json.get(base, ["services", "snuba-api", "image"], "").require(Str)?
  guard rx"^ghcr.io/getsentry/snuba@sha256:[0-9a-f]{64}$".matches(image) else { fail "missing Snuba pin" }
  let docker = ["--host", "unix:///var/run/docker.sock"]
  let id = (run.text docker @docker create --network none --pull never $image).trim()
  guard rx"^[0-9a-f]{64}$".matches(id) else { fail "unexpected temporary container ID" }
  let source = "/usr/src/snuba/snuba/cli/rust_consumer.py"
  let file = fp"{root}/rust_consumer.py"
  let result = run.capture --text docker @docker cp f"{id}:{source}" $file
  run docker @docker rm $id
  guard result.status.ok else { fail "cannot extract the pinned consumer" }
  guard hash.digest_file(file, "sha256")?.hex() == "bc3e27aa8e3eaf60e2c9d852973e175c50101fed27c7b254f8b998e51b3117cf" else {
    fail "unexpected upstream consumer"
  }
  run patch -f -F 0 -i patches/snuba/reexec.patch $file
  startup.check_consumer(file)
  run chmod 644 $file
}

main()
