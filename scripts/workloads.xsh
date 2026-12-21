##! Resolve development mode requirements from the pinned public configs.

enum Kind: Str { Service = "service", Compose = "compose", Supervisor = "supervisor" }

enum Application: Str { Sentry = "sentry", Snuba = "snuba" }

## Resolved local components and missing remote modes, each deduplicated.
export type Requirements = {local: List[Str], unresolved: List[Str]}

proc expand(configs: Map[Any], app: Str, mode: Str, parents: List[Str]) -> Result[Requirements, Error] {
  guard app not in parents else { fail f"dependency cycle at {app}" }
  let config = configs.get(app)?
  let selected = json.get(config, ["modes", mode], null).require(List[Str])?
  let dependencies = json.get(config, ["dependencies"], null).require(Map[Any])?
  var local = []
  var unresolved = []
  for name in selected {
    let dependency = dependencies.get(name)?
    let kind = json.get(dependency, ["type"], null).require(Kind)?
    if kind == .Service {
      let repo = json.get(dependency, ["remote", "repo_name"], null).require(Str)?
      let target = json.get(dependency, ["remote", "mode"], null).require(Str)?
      if repo in configs {
        let nested = expand(configs, repo, target, [@parents, app])?
        local += nested.local
        unresolved += nested.unresolved
      } else {
        unresolved += [f"{repo}/{target}"]
      }
    } else {
      let source = if kind == .Compose { "compose" } else { "supervisor" }
      local += [f"{app}/{source}/{name}"]
    }
  }
  Ok({local: set.from(local) |> sort, unresolved: set.from(unresolved) |> sort})
}

## Keep missing remote configs visible even when another dependency resolves.
export proc requirements(configs: Map[Any], app: Str, mode: Str) -> Result[Requirements, Error] {
  let root = match app.require(Application)? {
    Sentry => "sentry"
    Snuba => "snuba"
  }
  expand(configs, root, mode, [])
}
