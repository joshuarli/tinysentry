use parity

test population_extends_the_common_application_checks {
  let common = parity.application_cases(false)
  assert common == ["test_login.py", "test_cron.py", "test_maps.py"]
  assert parity.application_cases(true) == [@common, "test_population.py"]
  assert set.from(parity.integration_cases()).len() == 10
  assert "_integration-test/test_01_basics.py::test_receive_event" in parity.integration_cases()
}

test grouping_needs_the_right_pair {
  assert parity.grouped(["1", "1", "2", "3"])
  assert !parity.grouped(["1", "2", "1", "3"])
  assert !parity.grouped(["1", "2", "3", "4"])
  assert !parity.grouped(["1", "1", "2", "2"])
  assert !parity.grouped([])
}

test recorded_issues_survive_restart {
  let evidence = json.decode(p"reference/qualification.json".read_text()?)?
  let pins = json.decode(p"reference/pins.json".read_text()?)?
  let revision = json.get(pins, ["upstream", "self-hosted", "commit"], "").require(Str)?
  assert json.get(evidence, ["self_hosted"], "").require(Str)? == revision
  for profile in ["reference_errors", "reference_errors_after_full", "candidate_errors", "candidate_offline", "candidate_fresh", "candidate_full", "candidate_full_offline"] {
    let before = json.get(evidence, [profile, "before_restart"], []).require(List[Str])?
    let after = json.get(evidence, [profile, "after_restart"], []).require(List[Str])?
    assert parity.grouped(before)
    assert before == after
  }
  for profile in ["reference_errors_after_full", "candidate_fresh", "candidate_full", "candidate_full_offline"] {
    assert json.get(evidence, [profile, "release"], "").require(Str)? == "tinysentry@1.0.0"
    assert json.get(evidence, [profile, "release_search_count"], []).require(List[Int])? == [3, 3]
    assert json.get(evidence, [profile, "control_search_count"], []).require(List[Int])? == [0, 0]
  }
}

test incomplete_instances_never_start { |ctx|
  let root = test.temp_dir(ctx, name: "incomplete")?
  let launcher = p"scripts/xsh/run".resolve()?
  let script = p"scripts/reference/runtime.xsh".resolve()?
  cd (root) {
    for action in ["up", "qualify", "backlog"] {
      let result = run.capture --text sh $launcher $script errors $action
      assert !result.status.ok
      assert "incomplete initialization" in result.stderr
    }
  }?
}

test shutdown_rejects_forced_or_incomplete_stops {
  assert parity.stopped("web exited 143")
  assert parity.stopped("symbolicator-cleanup exited 0")
  assert !parity.stopped("symbolicator exited 137")
  assert !parity.stopped("web running 0")
  assert !parity.stopped("postgres exited 1")
}

test profile_changes_require_fresh_initialization { |ctx|
  let root = test.temp_dir(ctx, name: "mismatch")?
  let launcher = p"scripts/xsh/run".resolve()?
  let script = p"scripts/reference/runtime.xsh".resolve()?
  cd (root) {
    run mkdir -p .work/tmp/tinysentry
    p".work/tmp/tinysentry/.initialized".write("errors-only\n")
    p".work/tmp/tinysentry/.env.custom".write("COMPOSE_PROFILES=feature-complete\nSENTRY_BIND=127.0.0.1:9000\n")
    let result = run.capture --text sh $launcher $script errors up
    assert !result.status.ok
    assert "profile does not match initialization" in result.stderr
  }?
}

test restore_rejects_missing_or_corrupt_sources_offline { |ctx|
  let root = test.temp_dir(ctx, name: "offline")?
  let launcher = p"scripts/xsh/run".resolve()?
  let script = p"scripts/reference/runtime.xsh".resolve()?
  let pins = p"reference/pins.json".read_text()?
  let revision = json.get(json.decode(pins)?, ["upstream", "self-hosted", "commit"], "").require(Str)?
  cd (root) {
    run mkdir reference
    p"reference/pins.json".write(pins)
    let missing = run.capture --text sh $launcher $script full restore
    assert !missing.status.ok
    assert "missing cached source archive" in missing.stderr
    fp".work/tmp/{revision}.tar.gz".write("invalid")
    let damaged = run.capture --text sh $launcher $script full restore
    assert !damaged.status.ok
    assert "unexpected cached self-hosted source archive" in damaged.stderr
    assert !p".work/tmp/tinysentry".exists()?
  }?
}

test compact_stop_checks_every_service_once {
  let names = ["web", "taskworker", "launchpad-taskworker"]
  let clean = ["taskworker exited 0", "web exited 143", "launchpad-taskworker exited 0"]
  parity.shutdown(names, clean)
  for worker in ["taskworker", "launchpad-taskworker"] {
    let rest = [row for row in clean if !row.starts_with(worker + " ")]
    assert parity.shutdown(names, rest) is Err(_)
    assert parity.shutdown(names, [@rest, f"{worker} exited 137"]) is Err(_)
    assert parity.shutdown(names, [@rest, "web exited 0"]) is Err(_)
    assert parity.shutdown(names, [@rest, "extra exited 0"]) is Err(_)
  }
}
