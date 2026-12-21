use workloads

test development_plans_follow_remote_modes_and_keep_unknowns {
  let facts = json.decode(p"reference/upstream-facts.json".read_text()?)?
  let configs = json.get(facts, ["devservices", "configs"], null).require(Map[Any])?
  for app in ["sentry", "snuba"] {
    let modes = json.get(configs.get(app)?, ["modes"], null).require(Map[List[Str]])?
    for mode in modes.keys() {
      let plan = workloads.requirements(configs, app, mode)?
      assert plan.local.len() + plan.unresolved.len() > 0
    }
  }
  let minimal = workloads.requirements(configs, "sentry", "minimal")?
  assert minimal.local == ["snuba/compose/clickhouse", "snuba/compose/snuba"]
  assert minimal.unresolved == ["sentry-shared-kafka/default", "sentry-shared-postgres/default", "sentry-shared-redis/default"]
  let profiles = workloads.requirements(configs, "snuba", "containerized-profiles")?
  assert profiles.local.len() == 5 and "snuba/compose/functions-consumer" in profiles.local
  assert workloads.requirements(configs, "sentry", "unknown") is Err(_)
  let cycle = {modes: {default: ["self"]}, dependencies: {self: {type: "service", remote: {repo_name: "sentry", mode: "default"}}}}
  assert workloads.requirements(configs.set("sentry", cycle), "sentry", "default") is Err(_)
}
