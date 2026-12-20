use consumers

test shared_consumers_keep_cli_semantics {
  let profile = json.decode(p"reference/compose/feature-complete.json".read_text()?)?
  let commands = consumers.commands(profile)?
  assert commands.len() == 14
  for {key, value} in commands {
    for field in ["image", "entrypoint", "environment", "networks", "depends_on", "volumes", "healthcheck"] {
      let expected = json.get(profile, ["services", "events-consumer", field], null)
      assert expected != null
      assert json.get(profile, ["services", key, field], null) == expected
    }
    let original = json.get(profile, ["services", key, "command"], []).require(List[Str])?
    let heartbeat = f"/tmp/{key}.health"
    assert heartbeat in value
    assert "/tmp/health.txt" not in value
    let restored = [if arg == heartbeat { "/tmp/health.txt" } else { arg } for arg in value]
    assert ["run", "consumer", @restored] == original
  }
}

test incomplete_consumer_sets_fail_closed {
  assert consumers.commands({services: {}}) is Err(_)
  assert consumers.commands({services: {events: {command: ["run", "consumer", "events"]}}}) is Err(_)
}

test shared_snuba_preserves_cli_and_service_settings {
  let profile = json.decode(p"reference/compose/feature-complete.json".read_text()?)?
  let commands = consumers.snuba(profile)?
  assert commands.len() == 18
  let compact = consumers.topology(profile, true)?
  assert compact.len() == 23
  assert consumers.topology(profile, false)?.len() == 40
  assert "snuba-api" in compact and "snuba-api" not in commands
  for {key, value} in commands {
    assert key in compact == (key == "snuba-errors-consumer")
    for field in ["image", "entrypoint", "environment", "networks", "depends_on", "volumes"] {
      let expected = json.get(profile, ["services", "snuba-errors-consumer", field], null)
      assert json.get(profile, ["services", key, field], null) == expected
    }
    let original = json.get(profile, ["services", key, "command"], []).require(List[Str])?
    let heartbeat = f"/tmp/{key}.health"
    assert heartbeat in value and "/tmp/health.txt" not in value
    if key == "snuba-outcomes-accepted-consumer" {
      assert value == [@original, "--health-check-file", heartbeat]
    } else {
      assert [if arg == heartbeat { "/tmp/health.txt" } else { arg } for arg in value] == original
    }
  }
}

test unknown_snuba_services_fail_closed {
  assert consumers.snuba({services: {}}) is Err(_)
  let profile = json.decode(p"reference/compose/feature-complete.json".read_text()?)?
  let services = json.get(profile, ["services"], {}).require(Map[Any])?
  let changed = services.set("snuba-replacer", {command: ["new-command", "--health-check-file", "/tmp/health.txt"]})
  assert consumers.snuba({services: changed}) is Err(_)
}

test bounded_child_recovery {
  if (run.text uname -s).trim() == "Linux" {
    let root = p".".resolve()?
    for policy in ["off", "once"] {
      let result = env ({TINYSENTRY_CHILD_RECOVERY: policy, PYTHONPATH: f"{root}"}) {
        run.capture --text --timeout=10s python3 -B -S tests/fixtures/consumer_exit.py
      }?
      assert !result.status.ok and "exited unexpectedly" in result.stderr
      let lines = result.stdout.lines()
      let waiting = [line for line in lines if "-waiting pid=" in line]
      let attempts = [line for line in lines if line.starts_with("started ") and "-fault pid=" in line]
      assert waiting.len() == 1
      let expected = if policy == "once" { 2 } else { 1 }
      assert attempts.len() == expected
    }
  }
}
