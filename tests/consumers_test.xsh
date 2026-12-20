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
