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
  for profile in ["reference_errors", "candidate_errors", "candidate_offline"] {
    let before = json.get(evidence, [profile, "before_restart"], []).require(List[Str])?
    let after = json.get(evidence, [profile, "after_restart"], []).require(List[Str])?
    assert parity.grouped(before)
    assert before == after
  }
}
