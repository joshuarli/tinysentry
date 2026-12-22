use startup

test parallel_startup_is_explicit {
  for mode in ["parallel", "default"] {
    env ({TINYSENTRY_STARTUP: mode}) {
      assert startup.parallel()? == (mode == "parallel")
    }
  }
  env ({TINYSENTRY_STARTUP: "fast"}) {
    assert startup.parallel() is Err(_)
  }
}

test probes_preserve_the_pinned_checks_and_steady_state {
  let overlay = json.decode(p"oci/startup.json".read_text()?)?.require(Record)?
  assert overlay.keys() == ["services"]
  let services = json.get(overlay, ["services"], {}).require(Record)?
  let original = json.decode(p"reference/compose/feature-complete.json".read_text()?)?
  let targets = ["postgres", "pgbouncer", "clickhouse", "memcached", "kafka", "redis",
                 "seaweedfs", "snuba-api", "web", "symbolicator", "vroom", "nginx"]
  assert set.from(services.keys()) == set.from(targets)
  for name in targets {
    let service = json.get(services, [name], {}).require(Record)?
    assert service.keys() == ["healthcheck"]
    let probe = json.get(service, ["healthcheck"], {}).require(Record)?
    let expected = if name == "clickhouse" { ["start_interval", "start_period"] } else { ["start_interval"] }
    assert set.from(probe.keys()) == set.from(expected)
    assert json.get(probe, ["start_interval"], "").require(Str)? == "1s"
    let initial = json.get(original, ["services", name, "healthcheck", "start_period"], "").require(Str)?
    if name == "clickhouse" {
      assert initial == ""
      assert json.get(probe, ["start_period"], "").require(Str)? == "10s"
    } else {
      assert initial != ""
    }
  }
}

test staged_snuba_waits_for_fresh_heartbeats_and_bounds_clickhouse {
  let original = json.decode(p"reference/compose/feature-complete.json".read_text()?)?
  let services = json.get(original, ["services"], {}).require(Map[Any])?
  let overlay = json.decode(p"oci/snuba.json".read_text()?)?
  let changes = json.get(overlay, ["services"], {}).require(Record)?
  let selected = collect {
    for {key, value} in services {
      let command = json.get(value, ["command"], null)
      yield key when json.get(command, [0], "").require(Str)? == "rust-consumer"
    }
  }
  assert selected.len() == 12
  let fallback = ["snuba-group-attributes-consumer", "snuba-issue-occurrence-consumer", "snuba-transactions-consumer"]
  let database = json.get(changes, ["clickhouse"], {}).require(Record)?
  assert set.from(database.keys()) == set.from(["mem_limit", "environment"])
  assert json.get(database, ["mem_limit"], "").require(Str)? == "2g"
  let settings = json.get(database, ["environment"], {}).require(Record)?
  assert settings.keys() == ["MAX_MEMORY_USAGE_RATIO"]
  assert json.get(settings, ["MAX_MEMORY_USAGE_RATIO"], "").require(Str)? == "0.6"
  let mounted = [key for key in changes.keys() if key not in ["snuba-api", "clickhouse"]]
  assert mounted.len() == 9
  assert set.from(selected) == set.from(mounted + fallback)
  let api = json.get(changes, ["snuba-api"], {}).require(Record)?
  assert set.from(api.keys()) == set.from(["healthcheck", "depends_on"])
  let probe = json.get(api, ["healthcheck"], {}).require(Record)?
  assert probe.keys() == ["start_period"]
  assert json.get(probe, ["start_period"], "").require(Str)? == "45s"
  let gates = json.get(api, ["depends_on"], {}).require(Record)?
  assert set.from(gates.keys()) == set.from(mounted)
  for key in mounted {
    let gate = json.get(gates, [key], {}).require(Record)?
    assert gate.keys() == ["condition"]
    assert json.get(gate, ["condition"], "").require(Str)? == "service_healthy"
    assert !json.get(services, [key, "healthcheck", "test"], []).require(List[Str])?.is_empty()
    let service = json.get(changes, [key], {}).require(Record)?
    assert set.from(service.keys()) == set.from(["volumes", "tmpfs"])
    assert json.get(service, ["tmpfs"], []).require(List[Str])? == ["/tmp:mode=1777"]
    let command = json.get(services, [key, "command"], []).require(List[Str])?
    assert "--health-check-file" in command and "/tmp/health.txt" in command
    assert json.get(service, ["volumes"], []).require(List[Str])? == ["./rust_consumer.py:/usr/src/snuba/snuba/cli/rust_consumer.py:ro"]
  }
}

test replicated_layout_is_fixed_at_initialization { |ctx|
  let root = test.temp_dir(ctx, name: "layout")?
  assert !startup.replicated(root)?
  env ({TINYSENTRY_CLICKHOUSE: "replicated"}) {
    assert startup.replicated(root) is Err(_)
  }
  let marker = fp"{root}/.clickhouse"
  marker.write("replicated\n")
  assert startup.replicated(root)?
  marker.write("other\n")
  assert startup.replicated(root) is Err(_)
}

test replicated_layout_requires_a_full_initialization { |ctx|
  let root = test.temp_dir(ctx, name: "replicated")?
  let launcher = p"scripts/xsh/run".resolve()?
  let script = p"scripts/reference/runtime.xsh".resolve()?
  cd (root) {
    for argv in [["errors", "init"], ["full", "seed"], ["full", "restore"]] {
      let result = env ({TINYSENTRY_CLICKHOUSE: "replicated"}) {
        run.capture --text sh $launcher $script @argv
      }?
      assert !result.status.ok
      assert "replicated ClickHouse requires make full-init" in result.stderr
      assert !p".work/tmp/tinysentry".exists()?
    }
  }?
}

test replicated_overlay_reaches_every_snuba_process {
  let original = json.decode(p"reference/compose/feature-complete.json".read_text()?)?
  let services = json.get(original, ["services"], {}).require(Map[Any])?
  let overlay = json.decode(p"oci/replicated.json".read_text()?)?
  let changes = json.get(overlay, ["services"], {}).require(Record)?
  let configured = collect {
    for {key, value} in services {
      yield key when json.get(value, ["environment", "SNUBA_SETTINGS"], null) != null
    }
  }
  assert configured.len() == 19
  assert set.from(changes.keys()) == set.from([@configured, "clickhouse"])
  for key in configured {
    let settings = json.get(changes, [key, "environment"], {}).require(Record)?
    assert json.get(settings, ["SNUBA_SETTINGS"], "").require(Str)? == "/etc/snuba/replicated_snuba.py"
    assert json.get(changes, [key, "volumes"], []).require(List[Str])? == ["../../../oci/replicated_snuba.py:/etc/snuba/replicated_snuba.py:ro"]
  }
}

test unknown_consumer_experiment_fails_closed {
  env ({TINYSENTRY_SNUBA: "invalid"}) {
    assert startup.reexec() is Err(_)
  }
}

test damaged_consumer_is_rejected_before_start { |ctx|
  let root = test.temp_dir(ctx, name: "snuba")?
  let launcher = p"scripts/xsh/run".resolve()?
  let script = p"scripts/reference/runtime.xsh".resolve()?
  cd (root) {
    run mkdir -p .work/tmp/tinysentry
    p".work/tmp/tinysentry/.initialized".write("feature-complete\n")
    p".work/tmp/tinysentry/.env.custom".write("COMPOSE_PROFILES=feature-complete\nSENTRY_BIND=127.0.0.1:9000\n")
    p".work/tmp/tinysentry/rust_consumer.py".write("invalid")
    let result = env ({TINYSENTRY_SNUBA: "exec"}) {
      run.capture --text sh $launcher $script errors up
    }?
    assert !result.status.ok
    assert "unexpected patched consumer" in result.stderr
  }?
}

test inline_refuses_unverified_configuration_before_docker { |ctx|
  let root = test.temp_dir(ctx, name: "inline")?
  let launcher = p"scripts/xsh/run".resolve()?
  let script = p"scripts/reference/concurrency.xsh".resolve()?
  cd (root) {
    run mkdir -p .work/tmp/tinysentry/sentry
    p".work/tmp/tinysentry/.initialized".write("feature-complete\n")
    p".work/tmp/tinysentry/sentry/sentry.conf.example.py".write("modified")
    for mode in ["standard", "inline"] {
      let result = run.capture --text sh $launcher $script $mode
      assert !result.status.ok
      assert "unexpected Sentry configuration template" in result.stderr
    }
  }?
}
