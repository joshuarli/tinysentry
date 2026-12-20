use parity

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
  for profile in ["reference_errors", "reference_errors_after_full", "candidate_errors", "candidate_offline", "candidate_fresh"] {
    let before = json.get(evidence, [profile, "before_restart"], []).require(List[Str])?
    let after = json.get(evidence, [profile, "after_restart"], []).require(List[Str])?
    assert parity.grouped(before)
    assert before == after
  }
  for profile in ["reference_errors_after_full", "candidate_fresh"] {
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
    for action in ["up", "qualify"] {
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
