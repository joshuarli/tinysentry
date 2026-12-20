use profiles

test explicit_lifecycle {
  assert profiles.targets(["dev-test"])? == ["dev-test"]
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
