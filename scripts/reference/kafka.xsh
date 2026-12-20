##! Compare fresh single-broker instances on a disposable Linux daemon.

proc trial(pair: Int, small: Bool, messages: Str) {
  let label = (run.text openssl rand -hex 8).trim()
  let project = f"ts-kafka-{label}"
  let extra = if small { ["-f", "oci/kafka.json"] } else { [] }
  let original = json.decode(p"reference/compose/feature-complete.json".read_text()?)?
  let overlay = json.decode(p"oci/errors.json".read_text()?)?
  let pinned = json.get(overlay, ["services", "kafka", "image"], "").require(Str)?
  guard rx"^confluentinc/cp-kafka@sha256:[0-9a-f]{64}$".matches(pinned) else { fail "missing Kafka image pin" }
  let broker = json.get(original, ["services", "kafka"], {}).require(Map[Any])?.set("image", pinned)
  let volumes = json.decode("{\"sentry-kafka\":{},\"sentry-kafka-log\":{},\"sentry-secrets\":{}}")?
  let config = fs.temp_sibling(p".work/tmp/kafka.json")?
  defer config.remove()
  config.write(json.encode({services: {kafka: broker}, volumes: volumes})?)
  let dc = ["--host", "unix:///var/run/docker.sock", "compose", "-p", project,
            "-f", f"{config}", @extra]
  let command = ["exec", "-T", "kafka"]
  let address = "127.0.0.1:29092"
  run docker @dc up --wait --wait-timeout 90 --no-deps --pull never --no-build kafka
  run docker @dc @command kafka-topics --bootstrap-server $address --create --topic fixture --partitions 1 --replication-factor 1
  let argv = ["docker", @dc, @command, "kafka-console-producer", "--bootstrap-server", address,
              "--topic", "fixture", "--producer-property", "acks=all"]
  let producer = process.command_argv("docker", argv, stdin: bytes.from_text(messages), timeout: 90s, accept: [0])
  let _ = process.run(producer)?
  time.sleep(3s)
  let id = (run.text docker @dc ps -q kafka).trim()
  guard rx"^[0-9a-f]{12,64}$".matches(id) else { fail "expected one broker" }
  let pid = (run.text docker --host "unix:///var/run/docker.sock" inspect --format "{{.State.Pid}}" $id).trim()
  guard fp"/proc/{pid}/exe".readlink()?.name() == "java" else { fail "expected Kafka JVM" }
  let rows = fp"/proc/{pid}/smaps_rollup".read_lines()?
  let pss = [line for line in rows if line.starts_with("Pss:")]
  guard pss.len() == 1 and pss[0].ends_with(" kB") else { fail "missing JVM PSS" }
  let kib = pss[0][4..pss[0].byte_len() - 3].trim() as Int
  let flags = run.text docker @dc @command jcmd 1 VM.flags
  let heap = if small { "536870912" } else { "1073741824" }
  guard f"-XX:MaxHeapSize={heap}" in flags else { fail "unexpected JVM heap" }
  run docker @dc stop --timeout 60 kafka
  let status = (run.text docker @dc ps --all --format "{{.ExitCode}}" kafka).trim()
  guard status in ["0", "143"] else { fail f"broker exited {status}" }
  run docker @dc up --wait --wait-timeout 90 --no-deps --pull never --no-build kafka
  let restored = run.text --timeout=90s docker @dc @command kafka-console-consumer --bootstrap-server $address --topic fixture --partition 0 --offset earliest --max-messages 2048 --timeout-ms 30000
  guard restored == messages else { fail "broker did not preserve the ordered fixture" }
  run docker @dc down --volumes
  print --flush (json.encode({pair: pair, small: small, pss_kib: kib, records: 2048})?)
}

proc main() {
  p".work/tmp".mkdir()
  let payload = ["0123456789abcdef" for _ in range(32)].join("")
  let messages = [f"{index}:{payload}\n" for index in range(2048)].join("")
  for i in range(5) {
    let first = i % 2 == 1
    trial(i, first, messages)
    trial(i, !first, messages)
  }
}

main()
