use profiles
use workloads

proc main() {
  let docker = ["--host", "unix:///var/run/docker.sock"]
  let project = "label=com.docker.compose.project=tinysentry"
  if args == ["--help"] or args.is_empty() {
    print "tinysentry init | identity | dev-test | dev-trace | dev-plan sentry|snuba MODE | up --profile standard|compact | status | logs SERVICE | stop --profile standard|compact"
    return
  }
  if args.len() == 3 and args[0] == "dev-plan" {
    let facts = json.decode(p"reference/upstream-facts.json".read_text()?)?
    let configs = json.get(facts, ["devservices", "configs"], null).require(Map[Any])?
    print (json.encode(workloads.requirements(configs, args[1], args[2])?)?)
    return
  }
  if args == ["identity"] {
    guard p".work/tmp/tinysentry/.initialized".read_text()? == "feature-complete\n" else {
      fail "requires an initialized full instance"
    }
    print (profiles.relay_id(p".work/tmp/tinysentry/relay/credentials.json".read_text()?)?)
    return
  }
  if args == ["status"] {
    run docker @docker ps --all --filter $project --format "table {{.Names}}\t{{.Status}}"
    return
  }
  if args.len() == 2 and args[0] == "logs" {
    let name = args[1]
    guard rx"^[a-z0-9-]+$".matches(name) else { fail "invalid service name" }
    let id = (run.text docker @docker ps -aq --no-trunc --filter $project --filter f"label=com.docker.compose.service={name}").trim()
    guard rx"^[0-9a-f]{64}$".matches(id) else { fail "expected one matching service" }
    run docker @docker logs --tail 100 $id
    return
  }
  for target in profiles.targets(args)? {
    run --timeout=3600s sh bootstrap/buildlib-tasks tasks/tasks.xsh run $target
  }
}

main()
