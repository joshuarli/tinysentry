##! P0 reference invariants: pins, locks, inventory counts and exclusions.
##!
##! These tests read committed artifacts only. They never fetch from the
##! network and never regenerate anything; `make reference-check` covers
##! regeneration freshness.

proc load_json(file: Path) -> Result[Record, Error] {
  json.decode(file.read_text()?)?.require(Record)
}

proc json_str(doc: Record, key: Str) -> Result[Str, Error] {
  json.get(doc, [key], "").require()
}

proc json_map(doc: Record, key: Str) -> Result[Record, Error] {
  json.get(doc, [key], {}).require(Record)
}

proc json_list(doc: Record, key: Str) -> Result[List[Any], Error] {
  json.get(doc, [key], []).require()
}

proc lock_rows(file: Path) -> Result[List[List[Str]], Error] {
  var out = []
  for line in file.read_text()?.split("\n") {
    let trimmed = line.trim()
    if ! trimmed.is_empty() and ! trimmed.starts_with("#") {
      out += [trimmed.split(" ")]
    }
  }

  Ok(out)
}

proc runtime_rows(rows: List[List[Str]]) -> List[List[Str]] {
  [row for row in rows if row.len() == 5 and row[0] in [
    "aarch64-apple-darwin",
    "aarch64-unknown-linux-musl",
    "x86_64-unknown-linux-musl",
  ]]
}

test pins_match_upstream_facts {
  let pins = load_json(p"reference/pins.json")?
  let facts = load_json(p"reference/upstream-facts.json")?
  let pins_upstream = json_map(pins, "upstream")?
  let derived_from = json_map(facts, "derived_from")?

  for repo in ["self-hosted", "sentry", "snuba", "devservices"] {
    let pin_row = json_map(pins_upstream, repo)?
    let pin_commit = json_str(pin_row, "commit")?
    let fact_commit = json_str(derived_from, repo)?
    assert pin_commit == fact_commit
    assert pin_commit.byte_len() == 40
  }

  let self_hosted = json_map(pins_upstream, "self-hosted")?
  assert json_str(self_hosted, "tag")? == "26.12.1"
  let devservices = json_map(pins_upstream, "devservices")?
  assert json_str(devservices, "tag")? == "1.6.1"
}

test pins_carry_no_placeholder_secret {
  let text = p"reference/pins.json".read_text()?
  assert text.find("supersecret") == null
  assert text.find("LAUNCHPAD_RPC_SHARED_SECRET") == null

  let facts = load_json(p"reference/upstream-facts.json")?
  let self_hosted = json_map(facts, "self_hosted")?
  let env_defaults = json_map(self_hosted, "env_defaults")?
  assert env_defaults.get("LAUNCHPAD_RPC_SHARED_SECRET") is Err(_)
  let omitted = json_list(self_hosted, "env_defaults_omitted")?
  assert omitted.len() == 1
  let first = omitted[0].require(Record)?
  assert json_str(first, "key")? == "LAUNCHPAD_RPC_SHARED_SECRET"

  let helpers = json_list(self_hosted, "install_helpers")?
  assert helpers.len() == 2
  let steps = json_list(self_hosted, "install_steps")?
  assert steps.len() == 29
  for step in steps {
    assert step.require(Str)? != "_logging"
    assert step.require(Str)? != "_lib"
  }
}

test tooling_locks_agree_on_xsh_runtime {
  let pins = load_json(p"reference/pins.json")?
  let tooling = json_map(pins, "tooling")?
  let xsh = json_map(tooling, "xsh")?
  let xsh_commit = json_str(xsh, "release_commit")?

  let pinned_runtime = lock_rows(p"bootstrap/buildlib-tasks.lock")? |> runtime_rows(_)
  assert pinned_runtime.len() == 3
  for row in pinned_runtime {
    assert row[4] == xsh_commit
  }

  let xsh_rows = lock_rows(p"scripts/xsh/xsh-runtime.lock")? |> runtime_rows(_)
  assert xsh_rows.len() == 3
  assert xsh_rows == pinned_runtime
  let tools = lock_rows(p"scripts/xsh/xsht.lock")? |> runtime_rows(_)
  assert tools.len() == pinned_runtime.len()
  for index, row in tools {
    assert row[0] == pinned_runtime[index][0]
    assert row[1] == pinned_runtime[index][1].replace("/xsh-release-", with: "/xsht-release-")
    assert row[4] == xsh_commit
  }
}

test buildlib_lock_has_archive_and_modules {
  let rows = lock_rows(p"bootstrap/buildlib-tasks.lock")?
  let archives = [row for row in rows if row.len() >= 1 and row[0] == "archive"]
  assert archives.len() == 1
  let archive_row = archives[0]
  assert archive_row[1].find("buildlib-xsh.zip") != null
  assert archive_row[2] == "273735"

  let pins = load_json(p"reference/pins.json")?
  let tooling = json_map(pins, "tooling")?
  let buildlib = json_map(tooling, "buildlib")?
  assert json_str(buildlib, "archive_sha256")? == archive_row[3]
  assert json_str(buildlib, "release_tag")? in archive_row[1]

  let modules = [row for row in rows if row.len() == 3 and row[0] == "module"]
  assert modules.len() == 30
  for mod_row in modules {
    assert mod_row[1].ends_with(".xsh")
    assert mod_row[2].byte_len() == 64
  }

  assert "task_runner.xsh" in [mod_row[1] for mod_row in modules]
}

test inventory_profile_counts_and_membership {
  let inventory = load_json(p"reference/inventory.json")?
  let services = json_map(inventory, "services")?
  assert services.keys().len() == 53

  let profiles = json_map(inventory, "profiles")?
  let feature = json_map(profiles, "feature-complete")?
  let errors = json_map(profiles, "errors-only")?
  let unprofiled = json_map(profiles, "unprofiled")?
  assert json.get(feature, ["service_count"], 0).require(Int)? == 53
  assert json.get(errors, ["service_count"], 0).require(Int)? == 28
  assert json.get(unprofiled, ["service_count"], 0).require(Int)? == 28

  let profiled = json_list(feature, "profiled_services")?
  assert profiled.len() == 25
  let plain = json_list(feature, "unprofiled_services")?
  assert plain.len() == 28
  for name in profiled {
    let svc = json_map(services, name.require()?)?
    assert json_list(svc, "profiles")?.len() == 1
    assert json_list(svc, "present_in")?.len() == 1
  }

  for name in services.keys() {
    let svc = json_map(services, name)?
    assert ! name.starts_with("seer")
    assert json_str(svc, "role")? != "unknown"
    let image = json_str(svc, "image")?
    assert image.find("seer") == null
    assert image.find("/getsentry/getsentry") == null
  }
}

test inventory_images_volumes_ports_and_measurements {
  let inventory = load_json(p"reference/inventory.json")?
  let images = json_list(inventory, "images")?
  assert images.len() == 18
  let digest_pinned = [img for img in images if json.get(img.require(Record)?, ["digest_pinned"], false).require(Bool)?]
  assert digest_pinned.len() == 2
  for img in images {
    let row = img.require(Record)?
    assert json.get(row, ["license_status"], "").require(Str)? != "verified"
  }

  let volumes = json_list(inventory, "named_volumes")?
  assert volumes.len() == 16
  let networks = json_list(inventory, "networks")?
  assert networks.len() == 1
  assert networks[0].require(Str)? == "default"

  let ports = json_list(inventory, "ports")?
  assert ports.len() == 1
  let port = ports[0].require(Record)?
  assert json_str(port, "service")? == "nginx"
  assert json.get(port, ["target"], 0).require(Int)? == 80
  assert json_str(port, "published")? == "9000"

  let measurements = json_map(inventory, "measurements")?
  assert json_str(measurements, "status")? == "not-collected"
  assert json_str(measurements, "reason")? != ""
}

test inventory_license_summary_and_exclusions {
  let inventory = load_json(p"reference/inventory.json")?
  let licenses = json_map(inventory, "licenses")?
  assert json.get(licenses, ["component_count"], 0).require(Int)? == 31
  let counts = json_map(licenses, "status_counts")?
  assert json.get(counts, ["verified"], 0).require(Int)? == 10
  assert json.get(counts, ["review-pending"], 0).require(Int)? == 20
  assert json.get(counts, ["blocked-unpinned"], 0).require(Int)? == 1

  let source = load_json(p"reference/licenses.json")?
  let exclusions = json_list(source, "exclusions")?
  let ids = [exclusion.require(Record)?.get("id")?.require(Str)? for exclusion in exclusions]
  assert "seer" in ids
  assert "private-consumer-configs" in ids
  assert "private-registries-and-credentials" in ids
  assert "saas-only-features" in ids
}

test errors_overlay_pins_images_and_isolates_external_storage {
  let source = load_json(p"reference/compose/errors-only.json")?
  let overlay = load_json(p"oci/errors.json")?
  let services = json_map(source, "services")?
  let locked = json_map(overlay, "services")?
  assert set.from(locked.keys()) == set.from(services.keys())
  for name in services.keys() {
    let before = json_map(services, name)?
    let after = json_map(locked, name)?
    let image = json_str(after, "image")?
    assert json_str(json_map(after, "logging")?, "driver")? == "local"
    if before.get("build") is Ok(_) {
      assert image.starts_with("tinysentry-")
      assert image.ends_with(":26.12.1")
    } else {
      let repo = json_str(before, "image")?.split(":")[0]
      assert image.split(":")[0].split("@")[0] == repo
      assert rx"@sha256:[0-9a-f]{64}$".matches(image)
    }
  }
  let base = json.get(overlay, ["services", "web", "build", "args", "SENTRY_IMAGE"], "").require(Str)?
  assert rx"^ghcr\.io/getsentry/sentry@sha256:[0-9a-f]{64}$".matches(base)
  let volumes = json_map(source, "volumes")?
  let replacements = json_map(overlay, "volumes")?
  for name in volumes.keys() {
    if json.get(volumes, [name, "external"], false).require(Bool) {
      assert !json.get(replacements, [name, "external"], true).require(Bool)?
    }
  }
}

test full_overlay_extends_the_locked_errors_profile {
  let original = json_map(load_json(p"reference/compose/feature-complete.json")?, "services")?
  let base = json_map(load_json(p"oci/errors.json")?, "services")?
  let extra = json_map(load_json(p"oci/full.json")?, "services")?
  assert extra.keys().len() == 25
  assert set.from([@base.keys(), @extra.keys()]) == set.from(original.keys())
  for name in extra.keys() {
    assert name not in base.keys()
    let source = json_str(json_map(original, name)?, "image")?
    let service = json_map(extra, name)?
    let image = json_str(service, "image")?
    assert json_str(json_map(service, "logging")?, "driver")? == "local"
    if source == "sentry-self-hosted-local" {
      assert image == json_str(json_map(base, "web")?, "image")?
    } else {
      assert image.split("@")[0] == source.split(":")[0]
      assert rx"@sha256:[0-9a-f]{64}$".matches(image)
    }
  }
}

test full_attribution_matches_services_and_totals {
  let original = json_map(load_json(p"reference/compose/feature-complete.json")?, "services")?
  let data = json_map(load_json(p"reference/qualification.json")?, "candidate_full")?
  let summary = json_map(data, "attribution")?
  let rows = p"reference/full-services.jsonl".read_lines()?
  let pss = json.get(summary, ["pss_kib"], []).require(List[Int])?
  let memory = json.get(summary, ["cgroup_bytes"], []).require(List[Int])?
  assert rows.len() == 53
  var cpu = 0
  var first = 0
  var last = 0
  var first_bytes = 0
  var last_bytes = 0
  let names = collect {
    for line in rows {
      let row = json.decode(line)?.require(Record)?
      let pair = json.get(row, ["pss_kib"], []).require(List[Int])?
      let bytes_used = json.get(row, ["cgroup_bytes"], []).require(List[Int])?
      assert pair.len() == 2 and bytes_used.len() == 2
      first += pair[0]
      last += pair[1]
      first_bytes += bytes_used[0]
      last_bytes += bytes_used[1]
      let elapsed = json.get(row, ["cpu_usec"], -1).require(Int)?
      assert elapsed >= 0
      cpu += elapsed
      var program_pss = 0
      for program in json_list(row, "programs")? {
        program_pss += json.get(program, ["pss_kib"], -1).require(Int)?
      }
      assert program_pss == pair[1]
      yield json_str(row, "service")?
    }
  }
  assert set.from(names) == set.from(original.keys())
  assert [first, last] == pss
  assert [first_bytes, last_bytes] == memory
  assert cpu == json.get(summary, ["cpu_usec"], -1).require(Int)?
}

test isolated_kafka_trials_are_paired_and_complete {
  let rows = json.decode(p"reference/kafka-arm64.json".read_text()?)?.require(List[Record])?
  assert rows.len() == 10
  for index in range(10) {
    let row = rows[index]
    let pair = json.get(row, ["pair"], -1).require(Int)?
    assert index == 2 * pair + index % 2
    assert json.get(row, ["small"], null).require(Bool)? == ((pair + index) % 2 == 1)
    assert json.get(row, ["records"], 0).require(Int)? == 2048
    assert json.get(row, ["pss_kib"], 0).require(Int)? > 0
  }
}

test full_worker_trials_keep_the_expected_pair_order {
  let rows = json.decode(p"reference/workers-amd64.json".read_text()?)?.require(List[Record])?
  assert rows.len() == 10
  for index in range(10) {
    let row = rows[index]
    let pair = json.get(row, ["pair"], -1).require(Int)?
    assert index == 2 * pair + index % 2
    let workers = if (pair + index) % 2 == 1 { 1 } else { 4 }
    assert json.get(row, ["workers"], 0).require(Int)? == workers
    assert json.get(row, ["processes"], 0).require(Int)? >= workers
    let pss = json.get(row, ["pss_kib"], 0).require(Int)?
    assert pss > 0 and pss < json.get(row, ["total_pss_kib"], 0).require(Int)?
  }
}
