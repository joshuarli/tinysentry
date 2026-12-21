use profiles

test compact_skips_external_metadata_without_changing_other_settings {
  let original = "FIRST = False\nSENTRY_AIR_GAP = False\nLAST = False\n"
  let compact = profiles.compact_config(original)?
  assert compact.previous == "FIRST = False\nSENTRY_AIR_GAP = True\nLAST = False\n"
  assert compact.current == compact.previous + "SENTRY_BEACON = False\n"
  assert profiles.compact_config(compact.current) is Err(_)
  assert profiles.compact_config(compact.previous) is Err(_)
  assert profiles.compact_config(original + original) is Err(_)
  assert profiles.compact_config("# SENTRY_AIR_GAP = False\n") is Err(_)
}

test compact_expires_only_idle_relay_connections {
  let relay = "upstream relay {\n\t\tserver relay:3000;\n\t\tkeepalive 2;\n\t}"
  let web = "upstream sentry {\n\t\tserver web:9000;\n\t\tkeepalive 2;\n\t}"
  let source = relay + "\n" + web
  let updated = profiles.compact_nginx(source)?
  assert updated.ends_with(web)
  assert "keepalive 2;\n\t\tkeepalive_timeout 3s;" in updated
  assert profiles.compact_nginx(web) is Err(_)
  assert profiles.compact_nginx(source + relay) is Err(_)
  assert profiles.compact_nginx(updated) is Err(_)
}

test identity_only_returns_the_relay_uuid {
  let id = "12345678-1234-4567-89ab-123456789abc"
  assert profiles.relay_id(json.encode({id: id, secret_key: "synthetic"})?)? == id
  for invalid in ["{", "null", "{}", json.encode({id: 42})?, json.encode({id: id + " synthetic"})?,
                  json.encode({id: "00000000-0000-0000-0000-000000000000"})?] {
    assert profiles.relay_id(invalid) is Err(_)
  }
}

test identity_does_not_expose_local_credentials { |ctx|
  let root = test.temp_dir(ctx, name: "identity")?
  let launcher = p"scripts/xsh/run".resolve()?
  let script = p"scripts/cli.xsh".resolve()?
  cd (root) {
    run mkdir -p .work/tmp/tinysentry/relay
    let credentials = p".work/tmp/tinysentry/relay/credentials.json"
    let id = "12345678-1234-4567-89ab-123456789abc"
    credentials.write(json.encode({id: id, secret_key: "synthetic"})?)
    let partial = run.capture --text sh $launcher $script identity
    assert !partial.status.ok and partial.stdout.is_empty()
    p".work/tmp/tinysentry/.initialized".write("feature-complete\n")
    let result = run.capture --text sh $launcher $script identity
    assert result.status.ok and result.stdout == f"{id}\n" and result.stderr.is_empty()
    credentials.write("synthetic invalid JSON")
    let invalid = run.capture --text sh $launcher $script identity
    assert !invalid.status.ok and invalid.stdout.is_empty()
    assert "invalid local Relay identity" in invalid.stderr and !("synthetic" in invalid.stderr)
  }?
}

test explicit_lifecycle {
  assert profiles.targets(["dev-test"])? == ["dev-test"]
  assert profiles.targets(["dev-trace"])? == ["dev-trace"]
  assert profiles.targets(["dev-test", "--collect-only"]) is Err(_)
  assert profiles.targets(["init"])? == ["full-init"]
  assert profiles.targets(["up", "--profile", "compact"])? == ["compact-up"]
  assert profiles.targets(["stop", "--profile", "compact"])? == ["compact-stop"]
  assert profiles.targets(["up", "--profile", "standard"])? == ["full-standard", "up"]
  assert profiles.targets(["stop", "--profile", "standard"])? == ["stop"]
  assert profiles.targets(["up"]) is Err(_)
  assert profiles.targets(["up", "--profile", "dev"]) is Err(_)
  assert profiles.targets(["stop", "--profile", "compact", "--volumes"]) is Err(_)
  assert profiles.targets(["clean"]) is Err(_)
}
