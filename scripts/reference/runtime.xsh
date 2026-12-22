use parity
use seed
use startup

const BASE = "http://127.0.0.1:9000"
const PROJECT = "projects/sentry/internal"
const SETTINGS = "COMPOSE_PROFILES=errors-only\nSENTRY_BIND=127.0.0.1:9000\n"

proc compose(candidate: Bool) -> Result[List[Str], Error] {
  let root = if candidate { ".work/tmp/tinysentry" } else { ".work/tmp/self-hosted" }
  let project = if candidate { "tinysentry" } else { "sentry-self-hosted" }
  let settings = fp"{root}/.env.custom".read_text()?
  let full = settings == SETTINGS.replace("errors-only", with: "feature-complete")
  guard full or settings == SETTINGS else { fail "unexpected profile or bind address" }
  let expected = if full { 53 } else { 28 }
  let overlay = if !candidate { [] } else if full { ["-f", "oci/errors.json", "-f", "oci/full.json"] } else { ["-f", "oci/errors.json"] }
  let kafka = env.get_or("TINYSENTRY_KAFKA", "default")?
  guard kafka == "default" or (candidate and kafka == "small") else { fail "unexpected Kafka configuration" }
  let experiment = if kafka == "small" { ["-f", "oci/kafka.json"] } else { [] }
  let parallel = startup.parallel()?
  guard !parallel or (candidate and full) else { fail "parallel startup requires a full candidate" }
  let reexec = startup.reexec()?
  if reexec {
    guard candidate and full else { fail "exec Snuba requires a full candidate" }
    startup.check_consumer(fp"{root}/rust_consumer.py")
  }
  let replicated = candidate and startup.replicated(fp"{root}")?
  guard !replicated or full else { fail "replicated ClickHouse requires a full candidate" }
  let storage = if replicated { ["-f", "oci/replicated.json"] } else { [] }
  let consumers = if reexec { ["-f", "oci/snuba.json"] } else { [] }
  let probes = if parallel { ["-f", "oci/startup.json"] } else { [] }
  let argv = ["--host", "unix:///var/run/docker.sock", "compose", "-p", project, "--project-directory", root,
              "--env-file", f"{root}/.env", "--env-file", f"{root}/.env.custom",
              "-f", f"{root}/docker-compose.yml", @overlay, @experiment, @probes, @consumers, @storage]
  let resolved = run.text docker @argv config --format json
  let spec = json.decode(resolved)?
  let services = json.get(spec, ["services"], {}).require(Map[Any])?
  guard services.len() == expected and json.get(spec, ["name"], "").require(Str)? == project else {
    fail "unexpected reference project or profile"
  }
  for {key, value} in services {
    if key != "nginx" {
      guard json.get(value, ["ports"], []).require(List[Any])?.is_empty() else { fail f"unexpected port on {key}" }
    }
  }
  if candidate {
    let volumes = json.get(spec, ["volumes"], {}).require(Map[Any])?
    let expected_volumes = if full { 16 } else { 15 }
    guard volumes.len() == expected_volumes else { fail "incomplete candidate volume set" }
    for {key, value} in volumes {
      guard json.get(value, ["name"], "").require(Str)? == f"tinysentry_{key}" else {
        fail f"unexpected volume mapping for {key}"
      }
    }
  }
  let ports = json.get(spec, ["services", "nginx", "ports"], []).require(List[Any])?
  guard ports.len() == 1 and json.get(ports[0], ["host_ip"], "").require(Str)? == "127.0.0.1" and
    json.get(ports[0], ["published"], "").require(Str)? == "9000" else {
    fail "expected nginx on 127.0.0.1:9000"
  }
  Ok(argv)
}

proc up(dc: List[Str]) {
  run --timeout=420s docker @dc up --pull never --no-build --wait --wait-timeout 300
}

proc stop(dc: List[Str]) {
  run --timeout=300s docker @dc stop --timeout 60
}

proc input(argv: List[Str], body: Str) {
  let command = process.command_argv(argv[0], argv, stdin: bytes.from_text(body), timeout: 90s, accept: [0])
  let _ = process.run(command)?
}

proc login(dc: List[Str], jar: Path) {
  let password = (run.text openssl rand -hex 24).trim()
  let label = (run.text openssl rand -hex 6).trim()
  let email = f"fixture-{label}@example.com"
  input(["docker", @dc, "exec", "-T", "web", "sentry", "createuser", "--no-superuser", "--email", email],
        f"{password}\n{password}\n")
  let client: NonEmpty[Str] = ["curl", "-q", "--noproxy", "*", "-fsS", "--max-time", "15", "-o", "/dev/null",
                "-c", f"{jar}", "-b", f"{jar}"]
  run @client "http://127.0.0.1:9000/auth/login/"
  run @client "http://127.0.0.1:9000/api/0/auth/config/"
  for line in jar.read_text()?.split("\n") {
    let fields = line.split("\t")
    if fields.len() == 7 and fields[5] == "sc" {
      let body = json.encode({username: email, password: password})?
      guard rx"^[a-zA-Z0-9]+$".matches(fields[6]) else { fail "invalid CSRF cookie" }
      let options = f"header = \"X-CSRFToken: {fields[6]}\"\njson = {json.encode(body)?}\n"
      input([@client, "-e", f"{BASE}/auth/login/", "--config", "-", f"{BASE}/api/0/auth/login/"], options)
      return
    }
  }
  fail "missing login CSRF cookie"
}

proc fetch(jar: Path, endpoint: Str) -> Result[Record, Error] {
  let url = f"{BASE}/api/0/{endpoint}/"
  for _ in range(120) {
    let response = run.text curl -q --noproxy "*" -sS --max-time 10 -b $jar -w "\n%{http_code}" $url
    guard response.byte_len() >= 4 else { fail "missing HTTP status" }
    let status = response[response.byte_len() - 3..]
    if status == "200" {
      return json.decode(response[..response.byte_len() - 4])?.require(Record)
    }
    guard status == "404" else { fail f"{endpoint} returned HTTP {status}" }
    time.sleep(1s)
  }
  fail f"{endpoint} did not appear"
}

proc submit(jar: Path) -> Result[List[Str], Error] {
  let url = f"{BASE}/api/0/{PROJECT}/keys/"
  let response = run.text curl -q --noproxy "*" -fsS --max-time 10 -b $jar $url
  let keys = json.decode(response)?.require(List[Any])?
  guard !keys.is_empty() else { fail "no project key" }
  let key = json.get(keys[0], ["public"], "").require(Str)?
  let project = json.get(keys[0], ["projectId"], 0).require(Int)?
  guard rx"^[a-f0-9]{32}$".matches(key) and project > 0 else { fail "invalid project key" }
  let dsn = json.get(keys[0], ["dsn", "public"], "").require(Str)?
  guard dsn == f"http://{key}@127.0.0.1:9000/{project}" else {
    fail "expected the project to advertise a loopback DSN, check system.url-prefix"
  }
  let events = env ({SENTRY_DSN: dsn, NO_PROXY: "127.0.0.1"}) {
    run.text --timeout=25s .work/tmp/sdk/bin/python -I tests/fixtures/error.py
  }?
  let modules = p".work/tmp/js/node_modules".resolve()?
  let node = env ({SENTRY_DSN: dsn, NODE_PATH: f"{modules}", NO_PROXY: "127.0.0.1"}) {
    run.text --timeout=25s .work/tmp/js/node tests/fixtures/error.cjs
  }?
  let python = events.trim().split("\n")
  let ids = [@python, node.trim()]
  guard ids.len() == 4 and set.from(ids).len() == 4 else {
    fail "expected four distinct SDK events"
  }
  for id in ids {
    guard rx"^[a-f0-9]{32}$".matches(id) else { fail "SDK rejected event" }
  }
  Ok(ids)
}

proc search(jar: Path, version: Str) -> Result[List[Str], Error] {
  let url = f"{BASE}/api/0/organizations/sentry/issues/"
  let query = f"query=project:internal release:tinysentry@{version}"
  let body = run.text curl -q --noproxy "*" -fsS --max-time 10 -b $jar -G --data-urlencode $query $url
  let rows = json.decode(body)?.require(List[Any])?
  Ok([json.get(row, ["id"], "").require(Str)? for row in rows])
}

proc verify_search(jar: Path, groups: List[Str]) {
  for _ in range(60) {
    let found = search(jar, "1.0.0")?
    if found.len() == 3 and set.from(found) == set.from(groups) {
      guard search(jar, "0.0.0")?.is_empty() else { fail "unrelated release returned issues" }
      print --flush "release search returned exactly the three expected issues"
      return
    }
    time.sleep(1s)
  }
  fail "release search did not return the three expected issues"
}

proc issues(jar: Path, ids: List[Str]) -> Result[List[Str], Error] {
  let groups = collect {
    for index, id in ids {
      let event = fetch(jar, f"{PROJECT}/events/{id}")?
      let expected = ["tinysentry-python", "tinysentry-python", "tinysentry-control", "tinysentry-node"][index]
      guard json.get(event, ["eventID"], "").require(Str)? == id and
            json.get(event, ["metadata", "value"], "").require(Str)? == expected else {
        fail f"event payload mismatch for {id}"
      }
      let group = json.get(event, ["groupID"], "").require(Str)?
      guard rx"^[1-9][0-9]*$".matches(group) else { fail "missing issue ID" }
      yield group
    }
  }
  guard parity.grouped(groups) else { fail "fingerprint grouping mismatch" }
  for group in [groups[0], groups[2], groups[3]] {
    let issue = fetch(jar, f"issues/{group}")?
    guard json.get(issue, ["id"], "").require(Str)? == group and
          json.get(issue, ["project", "slug"], "").require(Str)? == "internal" else {
      fail f"wrong issue or project for {group}"
    }
  }
  let release = fetch(jar, "organizations/sentry/releases/tinysentry@1.0.0")?
  guard json.get(release, ["version"], "").require(Str)? == "tinysentry@1.0.0" else { fail "wrong release" }
  verify_search(jar, groups)
  Ok(groups)
}

proc resume_worker(dc: List[Str]) {
  run docker @dc unpause taskworker
}

proc queued(dc: List[Str], jar: Path) -> Result[List[List[Str]], Error] {
  run docker @dc pause taskworker
  defer resume_worker(dc)
  let batches = collect {
    for _ in range(10) {
      yield submit(jar)?
    }
  }
  Ok(batches)
}

proc backlog(dc: List[Str]) {
  guard "oci/full.json" in dc else { fail "requires the full candidate" }
  let jar = fs.temp_sibling(p".work/tmp/cookies")?
  defer jar.remove()
  jar.write("", mode: 0o600)
  login(dc, jar)
  let started = time.now()
  let batches = queued(dc, jar)?
  let resumed = time.now()
  let seen = collect {
    for batch in batches {
      for id in batch { yield id }
    }
  }
  let groups = issues(jar, batches[0])?
  for index, batch in batches {
    if index > 0 {
      guard issues(jar, batch)? == groups else { fail "grouping changed between batches" }
    }
  }
  guard set.from(seen).len() == 40 else { fail "expected forty distinct events" }
  let verified = time.now()
  print f"verified 40 events in three issues, pause cycle {resumed - started} ms, verification {verified - resumed} ms"
}

proc qualify(dc: List[Str], candidate: Bool) {
  let jar = fs.temp_sibling(p".work/tmp/cookies")?
  defer jar.remove()
  jar.write("", mode: 0o600)
  login(dc, jar)
  let ids = submit(jar)?
  print --flush f"submitted {ids.join(",")}"
  let groups = issues(jar, ids)?
  print --flush f"issues {groups.join(",")}"
  stop(dc)
  if candidate {
    let rows = run.text docker @dc ps --all --format "{{.Service}} {{.State}} {{.ExitCode}}"
    let statuses = rows.trim().lines()
    let expected = if "oci/full.json" in dc { 53 } else { 28 }
    guard statuses.len() == expected else { fail f"expected {expected} stopped services" }
    for line in statuses {
      guard parity.stopped(line) else { fail f"unexpected service exit: {line}" }
    }
  }
  up(dc)
  guard issues(jar, ids)? == groups else { fail "issue IDs changed after restart" }
  print "all four events and three issues persisted"
}

proc acquire(settings: Str, offline: Bool, replicated: Bool) {
  p".work/tmp".mkdir()
  guard !p".work/tmp/tinysentry".exists() else { fail "candidate already exists, refusing to initialize over it" }
  let pins = json.decode(p"reference/pins.json".read_text()?)?
  let commit = json.get(pins, ["upstream", "self-hosted", "commit"], "").require(Str)?
  let plugin = json.get(pins, ["third_party_sources", "sentry-nodestore-s3", "observed_commit"], "").require(Str)?
  let archive = fp".work/tmp/{commit}.tar.gz"
  let digest = "8ee947969b610b58985095e3058fb48b3af22c2fd142dc12638280c40235073c"
  if !archive.exists() {
    guard !offline else { fail "missing cached source archive" }
    let partial = fs.temp_sibling(archive)?
    let url = f"https://codeload.github.com/getsentry/self-hosted/tar.gz/{commit}"
    run curl -q --proto "=https" --max-time 120 -fsS -o $partial $url
    guard hash.digest_file(partial, "sha256")?.hex() == digest else {
      partial.remove()
      fail "unexpected self-hosted source archive"
    }
    partial.rename(to: archive)
  } else if hash.digest_file(archive, "sha256")?.hex() != digest {
    fail "unexpected cached self-hosted source archive"
  }
  let root = p".work/tmp/tinysentry"
  run mkdir -m 700 $root
  run tar -xzf $archive --strip-components=1 -C $root
  fp"{root}/.env.custom".write(settings)
  if replicated {
    fp"{root}/.clickhouse".write("replicated\n")
  }
  let recipe = fp"{root}/sentry/Dockerfile"
  let source = recipe.read_text()?
  let zip = f"{plugin}.zip#sha256=0d5d1a6f5b4e0d370214a23ccca87a9d2b0d88215b2abaaec47184513cc9dca2"
  guard "archive/main.zip" in source else { fail "unexpected nodestore installation" }
  recipe.write(source.replace("archive/main.zip", with: "archive/" + zip))
}

proc initialize(dc: List[Str], profile: Str, action: Str) {
  let volumes = run.text docker --host "unix:///var/run/docker.sock" volume ls -q --filter "name=^tinysentry_"
  guard volumes.trim().is_empty() else { fail "initialization requires empty tinysentry volumes" }
  let images = run.text docker @dc config --images
  for image in images.trim().split("\n") {
    continue when image.starts_with("tinysentry-")
    guard "@sha256:" in image else { fail "unpinned image" }
    let cached = run.capture --text docker --host "unix:///var/run/docker.sock" image inspect --format "{{.Id}}" $image
    if !cached.status.ok {
      guard action != "restore" else { fail f"missing cached image {image}" }
      run docker --host "unix:///var/run/docker.sock" pull $image
    }
  }
  if action == "restore" {
    seed.check()
  } else {
    run docker @dc build web clickhouse
    run docker @dc build sentry-cleanup
  }
  let root = p".work/tmp/tinysentry"
  for name in ["sentry/sentry.conf", "relay/config", "symbolicator/config"] {
    let suffix = if name == "sentry/sentry.conf" { "py" } else { "yml" }
    fp"{root}/{name}.example.{suffix}".copy(to: fp"{root}/{name}.{suffix}")
  }
  let key = (run.text openssl rand -hex 32).trim()
  let config = fp"{root}/sentry/config.example.yml".read_text()?
  guard "!!changeme!!" in config else { fail "missing system secret placeholder" }
  let settings = config.replace("!!changeme!!", with: key)
  fp"{root}/sentry/config.yml".write(settings + f"\nsystem.url-prefix: '{BASE}'\n")
  let relay = run.text docker @dc run --no-deps --rm -T --pull never relay credentials generate --stdout
  fp"{root}/relay/credentials.json".write(relay)
  run docker @dc run --no-deps --rm -T --pull never --user 0 --entrypoint mkdir web -p /data/files
  run docker @dc run --no-deps --rm -T --pull never --user 0 --entrypoint chown web "999:999" /data /data/files
  let early = if "oci/startup.json" in dc { ["clickhouse", "kafka", "redis", "memcached"] } else { [] }
  run docker @dc up --wait --wait-timeout 180 --pull never --no-build seaweedfs postgres pgbouncer @early
  run docker @dc exec -T seaweedfs mkdir -p /data/idx
  input(["docker", @dc, "exec", "-T", "seaweedfs", "weed", "shell"], "s3.bucket.create -name=nodestore\n")
  if profile == "feature-complete" {
    input(["docker", @dc, "exec", "-T", "seaweedfs", "weed", "shell"], "s3.bucket.create -name=profiles\n")
  }
  if action == "restore" {
    seed.restore_clickhouse(dc)
  }
  run docker @dc run --rm --pull never -T snuba-api bootstrap --force
  if action == "seed" {
    seed.capture_clickhouse(dc)
  }
  if action in ["seed", "restore"] {
    seed.restore(dc, action == "seed")
  }
  run docker @dc run --rm --pull never -T web upgrade --noinput --create-kafka-topics
  fp"{root}/.initialized".write_atomic(profile + "\n")
}

proc main() {
  if args == ["errors", "init"] or (args.len() == 2 and args[0] == "full" and args[1] in ["init", "seed", "restore"]) {
    guard !startup.reexec() else { fail "initialize before enabling exec Snuba" }
    let profile = if args[0] == "full" { "feature-complete" } else { "errors-only" }
    let replicated = startup.replication()?
    guard !replicated or args == ["full", "init"] else { fail "replicated ClickHouse requires make full-init" }
    acquire(SETTINGS.replace("errors-only", with: profile), args[1] == "restore", replicated)
    initialize(compose(true)?, profile, args[1])
    return
  }
  guard args.len() == 2 and args[0] in ["reference", "errors"] else {
    fail "expected reference or errors and an action"
  }
  let candidate = args[0] == "errors"
  if candidate and args[1] in ["up", "qualify", "backlog"] {
    let marker = p".work/tmp/tinysentry/.initialized"
    guard marker.exists() else {
      fail "incomplete initialization, see docs/errors.md before retrying"
    }
    let settings = p".work/tmp/tinysentry/.env.custom".read_text()?
    let profile = if settings == SETTINGS { "errors-only" } else { "feature-complete" }
    guard marker.read_text()? == profile + "\n" else { fail "profile does not match initialization" }
  }
  let dc = compose(candidate)?
  match args[1] {
    "backlog" => { backlog(dc) }
    "qualify" => { qualify(dc, candidate) }
    "up" => { up(dc) }
    "stop" => { stop(dc) }
    "status" => { run docker @dc ps --all }
    else => { fail "expected up, stop, status or qualify" }
  }
}

main()
