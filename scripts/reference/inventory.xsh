##! Build the deterministic TinySentry P0 reference inventory from committed upstream snapshots.
use consumers

const EXPECTED_FEATURE_SERVICES = 53
const EXPECTED_ERRORS_SERVICES = 28
const EXPECTED_PROFILED_SERVICES = 25

proc load_json(file: Path) -> Result[Any, Error] {
  json.decode(file.read_text()?)
}

proc load_map(file: Path) -> Result[Map[Any], Error] {
  load_json(file)?.require()
}

proc list_strings(value: Any) -> Result[List[Str], Error] {
  var out = []
  return Ok(out) when value == null
  let raw = value.require(List[Any])?
  for item in raw {
    out += [item.require(Str)?]
  }

  Ok(out)
}

proc sorted_strings(value: Any) -> Result[List[Str], Error] {
  let raw = list_strings(value)?
  Ok(raw |> sort)
}

pure flag_value(cmd: List[Str], flag: Str) -> Str? {
  let prefix = flag + "="
  for index, arg in cmd {
    if arg == flag {
      guard index + 1 >= cmd.len() else {
        return cmd[index + 1]
      }
    }

    return arg[prefix.byte_len()..] when arg.starts_with(prefix)
  }

  null
}

pure service_role(name: Str, entrypoint: List[Str], command: List[Str]) -> Str {
  if name in ["clickhouse", "postgres", "pgbouncer", "kafka", "memcached", "redis", "seaweedfs", "nginx", "smtp"] {
    return name
  }

  return "relay" when name == "relay"
  return "taskbroker" when name == "taskbroker"
  return "vroom" when name == "vroom"
  return "uptime-checker" when name == "uptime-checker"
  return "launchpad-worker" when name == "launchpad-taskworker"
  return "sentry-cleanup" when name == "sentry-cleanup"
  return "symbolicator" when name == "symbolicator"
  return "symbolicator-cleanup" when name == "symbolicator-cleanup"
  return "snuba-api" when name == "snuba-api"
  return "sentry-image" when name == "sentry-self-hosted-local"
  if ! entrypoint.is_empty() and entrypoint[0] == "/etc/sentry/entrypoint.sh" {
    if command.len() >= 3 and command[0] == "run" and command[1] == "consumer" {
      return "sentry-consumer"
    }

    if command.len() >= 2 and command[0] == "run" and command[1] == "taskworker" {
      return "sentry-taskworker"
    }

    if command.len() >= 2 and command[0] == "run" and command[1] == "taskworker-scheduler" {
      return "sentry-task-scheduler"
    }

    if command.len() >= 2 and command[0] == "run" and command[1] == "web" {
      return "sentry-web"
    }
  }

  return "snuba-rust-consumer" when ! command.is_empty() and command[0] == "rust-consumer"
  if ! command.is_empty() and command[0] == "accepted-outcomes-consumer" {
    return "snuba-accepted-outcomes-consumer"
  }

  if ! command.is_empty() and command[0] == "subscriptions-scheduler-executor" {
    return "snuba-subscription-scheduler"
  }

  return "snuba-replacer" when ! command.is_empty() and command[0] == "replacer"
  "unknown"
}

proc process_metadata(role: Str, command: List[Str]) -> Result[Map[Any], Error] {
  var meta: Map[Any] = {}
  meta = meta.set("role", role)
  if role == "sentry-consumer" {
    meta = meta.set("consumer_topic", command[2])
    let consumer_group = flag_value(command, "--consumer-group") ?? ""
    if consumer_group != "" { meta = meta.set("consumer_group", consumer_group) }
    let sync_topic = flag_value(command, "--synchronize-commit-log-topic") ?? ""
    if sync_topic != "" { meta = meta.set("synchronize_commit_log_topic", sync_topic) }
    let sync_group = flag_value(command, "--synchronize-commit-group") ?? ""
    if sync_group != "" { meta = meta.set("synchronize_commit_group", sync_group) }
  } else if role == "snuba-rust-consumer" {
    let storage = flag_value(command, "--storage") ?? ""
    if storage != "" { meta = meta.set("storage", storage) }
    let consumer_group = flag_value(command, "--consumer-group") ?? ""
    if consumer_group != "" { meta = meta.set("consumer_group", consumer_group) }
    let raw_topic = flag_value(command, "--raw-events-topic") ?? ""
    if raw_topic != "" { meta = meta.set("raw_events_topic", raw_topic) }
  } else if role == "snuba-accepted-outcomes-consumer" {
    let storage = flag_value(command, "--storage") ?? ""
    if storage != "" { meta = meta.set("storage", storage) }
    let consumer_group = flag_value(command, "--consumer-group") ?? ""
    if consumer_group != "" { meta = meta.set("consumer_group", consumer_group) }
    let topic = flag_value(command, "--accepted-outcomes-topic") ?? ""
    if topic != "" { meta = meta.set("accepted_outcomes_topic", topic) }
  } else if role == "snuba-subscription-scheduler" {
    let dataset = flag_value(command, "--dataset") ?? ""
    if dataset != "" { meta = meta.set("dataset", dataset) }
    let consumer_group = flag_value(command, "--consumer-group") ?? ""
    if consumer_group != "" { meta = meta.set("consumer_group", consumer_group) }
    let followed = flag_value(command, "--followed-consumer-group") ?? ""
    if followed != "" { meta = meta.set("followed_consumer_group", followed) }
  } else if role == "snuba-replacer" {
    let storage = flag_value(command, "--storage") ?? ""
    if storage != "" { meta = meta.set("storage", storage) }
  }

  Ok(meta)
}

proc compose_service_row(
  name: Str,
  svc: Map[Any],
  present_in: List[Str],
) -> Result[Map[Any], Error] {
  let image = json.get(svc, ["image"], "").require(Str)?
  let entrypoint = list_strings(json.get(svc, ["entrypoint"], []))?
  let command = list_strings(json.get(svc, ["command"], []))?
  let role = service_role(name, entrypoint, command)
  if role == "unknown" {
    fail f"unclassified service {name}"
  }

  let profiles = sorted_strings(json.get(svc, ["profiles"], []))?

  let depends_raw = json.get(svc, ["depends_on"], {}).require(Map[Any])?
  let depends_out: List[Any] = collect {
    for dep_name in depends_raw.keys() |> sort {
      let dep = json.get(depends_raw, [dep_name], {}).require(Map[Any])?
      var dep_row: Map[Any] = {}
      dep_row = dep_row.set("service", dep_name)
      dep_row = dep_row.set("condition", json.get(dep, ["condition"], "service_started").require(Str)?)
      yield dep_row
    }
  }

  let volumes_raw = json.get(svc, ["volumes"], []).require(List[Any])?
  let volumes_out: List[Any] = collect {
    for volume_item in volumes_raw {
      let volume = volume_item.require(Map[Any])?
      var volume_row: Map[Any] = {}
      volume_row = volume_row.set("type", json.get(volume, ["type"], "").require(Str)?)
      volume_row = volume_row.set("source", json.get(volume, ["source"], "").require(Str)?)
      volume_row = volume_row.set("target", json.get(volume, ["target"], "").require(Str)?)
      volume_row = volume_row.set("read_only", json.get(volume, ["read_only"], false).require(Bool)?)
      yield volume_row
    }
  }

  let ports_raw = json.get(svc, ["ports"], []).require(List[Any])?
  let ports_out: List[Any] = collect {
    for port_item in ports_raw {
      let port = port_item.require(Map[Any])?
      var port_row: Map[Any] = {}
      port_row = port_row.set("target", json.get(port, ["target"], 0).require(Int)?)
      port_row = port_row.set("published", json.get(port, ["published"], "").require(Str)?)
      port_row = port_row.set("protocol", json.get(port, ["protocol"], "").require(Str)?)
      port_row = port_row.set("mode", json.get(port, ["mode"], "").require(Str)?)
      yield port_row
    }
  }

  let networks_raw = json.get(svc, ["networks"], {}).require(Map[Any])?
  let networks = networks_raw.keys() |> sort
  let environment_raw = json.get(svc, ["environment"], {}).require(Map[Any])?
  let environment_keys = environment_raw.keys() |> sort

  let build_raw = json.get(svc, ["build"], {}).require(Map[Any])?
  let build_value: Any = if build_raw.is_empty() { null } else { build_raw }
  let healthcheck_raw = json.get(svc, ["healthcheck"], {}).require(Map[Any])?
  let healthcheck_value: Any = if healthcheck_raw.is_empty() { null } else { healthcheck_raw }

  var row: Map[Any] = {}
  row = row.set("name", name)
  row = row.set("image", image)
  row = row.set("build", build_value)
  row = row.set("role", role)
  row = row.set("process", process_metadata(role, command)?)
  row = row.set("profiles", profiles)
  row = row.set("present_in", present_in)
  row = row.set("entrypoint", entrypoint)
  row = row.set("command", command)
  row = row.set("depends_on", depends_out)
  row = row.set("volumes", volumes_out)
  row = row.set("ports", ports_out)
  row = row.set("networks", networks)
  row = row.set("environment_keys", environment_keys)
  row = row.set("healthcheck", healthcheck_value)
  row = row.set("pull_policy", json.get(svc, ["pull_policy"], null))
  row = row.set("restart", json.get(svc, ["restart"], null))
  Ok(row)
}

proc append_image_service(rows: Map[List[Str]], image: Str, service: Str) -> Map[List[Str]] {
  let prior = if let Ok(found) = rows.get(image) { found } else { [] }
  rows.set(image, [@prior, service])
}

proc bump_count(counts: Map[Int], key: Str) -> Map[Int] {
  let prior = counts.get(key) ?? { |_|
    0
  }
  counts.set(key, prior + 1)
}

proc build_inventory(root: Path) -> Result[Map[Any], Error] {
  let pins = load_map(fp"{root}/reference/pins.json")?
  let facts = load_map(fp"{root}/reference/upstream-facts.json")?
  let licenses = load_map(fp"{root}/reference/licenses.json")?

  let pins_schema = json.get(pins, ["schema"], "").require(Str)?
  guard pins_schema == "tinysentry.reference.pins.v1" else { fail "unexpected pins schema" }
  let facts_schema = json.get(facts, ["schema"], "").require(Str)?
  guard facts_schema == "tinysentry.reference.upstream-facts.v1" else { fail "unexpected upstream facts schema" }
  let licenses_schema = json.get(licenses, ["schema"], "").require(Str)?
  guard licenses_schema == "tinysentry.reference.licenses.v1" else { fail "unexpected licenses schema" }

  let pins_upstream = json.get(pins, ["upstream"], {}).require(Map[Any])?
  let derived_from = json.get(facts, ["derived_from"], {}).require(Map[Any])?
  for repo in ["self-hosted", "sentry", "snuba", "devservices"] {
    let pin_row = pins_upstream.get(repo)?.require(Map[Any])?
    let pin_commit = json.get(pin_row, ["commit"], "").require(Str)?
    let fact_commit = derived_from.get(repo)?.require(Str)?
    guard pin_commit == fact_commit else { fail f"{repo}: upstream facts commit differs from pins" }
  }

  var compose_paths: Map[Any] = {}
  compose_paths = compose_paths.set("feature-complete", "reference/compose/feature-complete.json")
  compose_paths = compose_paths.set("errors-only", "reference/compose/errors-only.json")
  compose_paths = compose_paths.set("unprofiled", "reference/compose/unprofiled.json")
  var compose_docs: Map[Map[Any]] = {}
  for key in compose_paths.keys() |> sort {
    let relative = compose_paths.get(key)?.require(Str)?
    let raw = fp"{root}/{relative}".read_text()?
    guard raw.find("/Users/") == null and raw.find(".work/tmp") == null else {
      fail f"{relative}: normalized manifest contains a host-specific path"
    }
    let doc = json.decode(raw)?.require(Map[Any])?
    compose_docs = compose_docs.set(key, doc)
  }

  let feature_doc = compose_docs.get("feature-complete")?
  let errors_doc = compose_docs.get("errors-only")?
  let unprofiled_doc = compose_docs.get("unprofiled")?
  let feature_services = json.get(feature_doc, ["services"], {}).require(Map[Any])?
  let errors_services = json.get(errors_doc, ["services"], {}).require(Map[Any])?
  let unprofiled_services = json.get(unprofiled_doc, ["services"], {}).require(Map[Any])?

  let feature_names = feature_services.keys() |> sort
  let errors_names = errors_services.keys() |> sort
  let unprofiled_names = unprofiled_services.keys() |> sort
  guard feature_names.len() == EXPECTED_FEATURE_SERVICES else { fail "feature-complete service count changed" }
  guard errors_names.len() == EXPECTED_ERRORS_SERVICES else { fail "errors-only service count changed" }
  guard unprofiled_names.len() == EXPECTED_ERRORS_SERVICES else { fail "unprofiled service count changed" }
  guard errors_names == unprofiled_names else { fail "errors-only and unprofiled service sets differ" }

  for name in feature_names {
    guard ! name.starts_with("seer") else { fail f"excluded closed-source service found: {name}" }
    let svc = feature_services.get(name)?.require(Map[Any])?
    let image = json.get(svc, ["image"], "").require(Str)?
    guard image.find("/getsentry/getsentry") == null and image.find("seer") == null else {
      fail f"{name}: private or closed-source image found"
    }
    let profiles = sorted_strings(json.get(svc, ["profiles"], []))?
    for profile in profiles {
      guard profile == "feature-complete" else { fail f"{name}: unexpected profile {profile}" }
    }
  }

  let license_components = json.get(licenses, ["components"], []).require(List[Any])?
  var license_by_image: Map[Map[Any]] = {}
  var license_status_counts: Map[Int] = {}
  for item in license_components {
    let component = item.require(Map[Any])?
    let status = json.get(component, ["status"], "unknown").require(Str)?
    license_status_counts = bump_count(license_status_counts, status)
    let image = json.get(component, ["image"], "").require(Str)?
    if image != "" {
      license_by_image = license_by_image.set(image, component)
    }
  }

  var services_out: Map[Any] = {}
  var profiled_names = []
  var image_services: Map[List[Str]] = {}
  var built_by_image: Map[Map[Any]] = {}
  var ports_out: List[Any] = []

  for name in feature_names {
    let svc = feature_services.get(name)?.require(Map[Any])?
    let image = json.get(svc, ["image"], "").require(Str)?
    guard license_by_image.get(image) is Ok(_) else {
      fail f"{name}: image {image} lacks a license inventory record"
    }
    let profiles = sorted_strings(json.get(svc, ["profiles"], []))?
    var present_in: List[Str] = ["errors-only", "feature-complete", "unprofiled"]
    if "feature-complete" in profiles {
      profiled_names += [name]
      guard errors_services.get(name) is Err(_) else {
        fail f"{name}: profiled service must be absent from errors-only manifest"
      }
      guard unprofiled_services.get(name) is Err(_) else {
        fail f"{name}: profiled service must be absent from unprofiled manifest"
      }
      present_in = ["feature-complete"]
    } else {
      guard errors_services.get(name) is Ok(_) else { fail f"{name}: absent from errors-only manifest" }
      guard unprofiled_services.get(name) is Ok(_) else { fail f"{name}: absent from unprofiled manifest" }
    }

    let row = compose_service_row(name, svc, present_in)?
    services_out = services_out.set(name, row)
    image_services = append_image_service(image_services, image, name)
    let build = json.get(svc, ["build"], {}).require(Map[Any])?
    if ! build.is_empty() {
      built_by_image = built_by_image.set(image, build)
      let args = json.get(build, ["args"], {}).require(Map[Any])?
      for arg_name in args.keys() |> sort {
        let arg_value = json.get(args, [arg_name], "").require(Str)?
        if arg_value.find("/") != null {
          guard license_by_image.get(arg_value) is Ok(_) else {
            fail f"{name}: build argument {arg_name}={arg_value} lacks a license inventory record"
          }
        }
      }
    }

    let ports = json.get(row, ["ports"], []).require(List[Any])?
    for port_item in ports {
      let port = port_item.require(Map[Any])?
      var exposed: Map[Any] = port
      exposed = exposed.set("service", name)
      ports_out += [exposed]
    }
  }

  let unprofiled_manifest_names = [name for name in feature_names if name not in profiled_names]
  guard profiled_names.len() == EXPECTED_PROFILED_SERVICES else {
    fail "feature-complete profiled service count changed"
  }
  guard unprofiled_manifest_names == unprofiled_names else {
    fail "unprofiled set does not match services without a profile"
  }

  let images_out: List[Any] = collect {
    for image in image_services.keys() |> sort {
      let users = image_services.get(image)?
      var build: Map[Any] = {}
      if built_by_image.get(image) is Ok(_) {
        build = built_by_image.get(image)?.require(Map[Any])?
      }

      let license = license_by_image.get(image)?.require(Map[Any])?
      let license_status = json.get(license, ["status"], "unknown").require(Str)?
      let license_name = json.get(license, ["license"], null)
      var row: Map[Any] = {}
      row = row.set("image", image)
      row = row.set("services", users |> sort)
      row = row.set("digest_pinned", image.find("@sha256:") != null)
      row = row.set("built", ! build.is_empty())
      let build_value: Any = if build.is_empty() { null } else { build }
      row = row.set("build", build_value)
      row = row.set("license", license_name)
      row = row.set("license_status", license_status)
      yield row
    }
  }

  let top_volumes = json.get(feature_doc, ["volumes"], {}).require(Map[Any])?
  let top_networks = json.get(feature_doc, ["networks"], {}).require(Map[Any])?
  var profile_manifests: Map[Any] = {}
  profile_manifests = profile_manifests.set("feature-complete", "reference/compose/feature-complete.json")
  profile_manifests = profile_manifests.set("errors-only", "reference/compose/errors-only.json")
  profile_manifests = profile_manifests.set("unprofiled", "reference/compose/unprofiled.json")

  var profiles_out: Map[Any] = {}
  var profile_rows: Map[List[Str]] = {
    ["feature-complete"]: feature_names,
    ["errors-only"]: errors_names,
    ["unprofiled"]: unprofiled_names,
  }
  for profile in profile_rows.keys() |> sort {
    let members = profile_rows.get(profile)?
    var row: Map[Any] = {}
    row = row.set("manifest", profile_manifests.get(profile)?)
    row = row.set("service_count", members.len())
    row = row.set("services", members)
    if profile == "feature-complete" {
      row = row.set("profiled_services", profiled_names |> sort)
      row = row.set("unprofiled_services", unprofiled_manifest_names |> sort)
    }

    profiles_out = profiles_out.set(profile, row)
  }

  var facts_upstream: Map[Any] = {}
  facts_upstream = facts_upstream.set("self_hosted", json.get(facts, ["self_hosted"], {}))
  facts_upstream = facts_upstream.set("sentry", json.get(facts, ["sentry"], {}))
  facts_upstream = facts_upstream.set("snuba", json.get(facts, ["snuba"], {}))
  facts_upstream = facts_upstream.set("devservices", json.get(facts, ["devservices"], {}))

  var license_summary: Map[Any] = {}
  license_summary = license_summary.set("source", "reference/licenses.json")
  license_summary = license_summary.set("component_count", license_components.len())
  license_summary = license_summary.set("status_counts", license_status_counts)
  license_summary = license_summary.set("tooling", json.get(licenses, ["tooling"], []))
  license_summary = license_summary.set("exclusions", json.get(licenses, ["exclusions"], []))

  var measurements: Map[Any] = {}
  measurements = measurements.set("status", "not-collected")
  measurements = measurements.set(
    "reason",
    "Repeated cold, cached and steady-state trials on matched Linux hosts remain outstanding.",
  )

  var baseline: Map[Any] = {}
  baseline = baseline.set("self_hosted_release", json.get(pins_upstream, ["self-hosted", "tag"], ""))
  baseline = baseline.set("pins", pins)
  baseline = baseline.set("compose_manifests", profile_manifests)

  var inventory: Map[Any] = {}
  inventory = inventory.set("schema", "tinysentry.reference.inventory.v1")
  inventory = inventory.set("as_of", json.get(pins, ["as_of"], ""))
  inventory = inventory.set("generated_by", "scripts/reference/inventory.xsh")
  inventory = inventory.set("baseline", baseline)
  inventory = inventory.set("profiles", profiles_out)
  inventory = inventory.set("services", services_out)
  inventory = inventory.set("images", images_out)
  inventory = inventory.set("named_volumes", top_volumes.keys() |> sort)
  inventory = inventory.set("networks", top_networks.keys() |> sort)
  inventory = inventory.set("ports", ports_out)
  inventory = inventory.set("upstream", facts_upstream)
  inventory = inventory.set("licenses", license_summary)
  inventory = inventory.set("blockers", json.get(pins, ["blockers"], []))
  inventory = inventory.set("measurements", measurements)
  Ok(inventory)
}

enum Operation: Str { Write = "--write", Check = "--check", Display = "" }

proc main() -> Result[Int, Error] {
  let root = process.script_path()?.resolve()?.parent().parent().parent()
  let mode = if args.is_empty() { Display } else { args[0].require(Operation)? }
  let inventory = build_inventory(root)?
  let encoded = json.encode(inventory, pretty: true)?
  let output = encoded + "\n"
  let target = fp"{root}/reference/inventory.json"
  if mode != Display {
    let profile = load_json(fp"{root}/reference/compose/feature-complete.json")?
    for compact in [false, true] {
      let name = if compact { "compact" } else { "prefork" }
      let overlay = fp"{root}/oci/{name}-profiles.yaml"
      let content = consumers.exclusions(profile, compact)?
      if mode == Write {
        overlay.write_atomic(content)
      } else {
        guard overlay.read_text()? == content else { fail f"stale {name} profiles, run make reference" }
      }
    }
  }
  if mode == Write {
    target.write(output)
    print f"wrote {target}"
    return Ok(0)
  }

  if mode == Check {
    guard target.exists() else {
      fail "reference/inventory.json is missing; run scripts/reference/inventory.xsh --write"
    }
    let existing = target.read_text()?
    if existing != output {
      fail "reference/inventory.json is stale; run scripts/reference/inventory.xsh --write"
    }

    print "reference inventory is current"
    return Ok(0)
  }

  print $encoded
  Ok(0)
}

exit main()?
