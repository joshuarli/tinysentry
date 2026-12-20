##! Docker Engine with the containerd image store on an isolated Linux guest.

## Map the pinned Compose spellings to canonical containerd image names.
export proc canonical(image: Str) -> Result[Str, Error] {
  guard rx"^[a-z0-9./-]+(:[A-Za-z0-9._-]+)?@sha256:[0-9a-f]{64}$".matches(image) else { fail "expected a digest-pinned image" }
  let parts = image.split("@")
  let name = parts[0].split(":")[0]
  let prefix = if !("/" in name) { "docker.io/library/" } else if "." in name.split("/")[0] { "" } else { "docker.io/" }
  Ok(prefix + name + "@" + parts[1])
}

## Only runtime images are needed alongside the three local builds.
export proc images() -> Result[List[Str], Error] {
  var pins = []
  for path in [p"oci/errors.json", p"oci/full.json"] {
    let overlay = json.decode(path.read_text()?)?
    let services = json.get(overlay, ["services"], {}).require(Map[Any])?
    for name in services.keys() {
      let image = json.get(services, [name, "image"], "").require(Str)?
      continue when image.starts_with("tinysentry-")
      let pin = canonical(image)?
      if pin not in pins { pins += [pin] }
    }
  }
  guard pins.len() == 15 else { fail "expected 15 pinned upstream runtime images" }
  Ok(pins)
}
