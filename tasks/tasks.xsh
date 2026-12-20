##! TinySentry task catalog. Run it with `bootstrap/buildlib-tasks`.

use task_runner

let root = process.script_path()?.resolve()?.parent().parent()

let catalog = task_runner.Catalog(
  steps: [
    task_runner.Step(name: "xsh-test", needs: [], resources: ["xsh-cache"], effects: [.Write],
                     action: .Argv(["xsht", "test"])),
    # tasks/tasks.xsh itself imports the pinned task_runner module, which the
    # standalone xsht binary cannot resolve outside the buildlib bootstrap;
    # the bootstrap validates the catalog on every invocation instead.
    task_runner.Step(name: "xsh-check", needs: [], resources: ["xsh-cache"], effects: [.Write],
                     action: .Argv(["xsht", "check", "scripts/", "tests/"])),
    task_runner.Step(name: "xsh-lint", needs: ["xsh-check"], resources: ["xsh-cache"], effects: [.Write],
                     action: .Argv(["xsht", "lint", "scripts/", "tests/"])),
    task_runner.Step(name: "reference-write", needs: [], resources: ["xsh-cache"], effects: [.Write],
                     action: .Argv(["sh", "scripts/xsh/run", "scripts/reference/inventory.xsh", "--write"])),
    task_runner.Step(name: "reference-check", needs: [], resources: ["xsh-cache"], effects: [.Write],
                     action: .Argv(["sh", "scripts/xsh/run", "scripts/reference/inventory.xsh", "--check"])),
  ],
  tasks: [
    task_runner.Task(name: "test", summary: "run the XSH test suite", targets: ["xsh-test"]),
    task_runner.Task(name: "lint", summary: "type-check and lint the XSH sources", targets: ["xsh-lint"]),
    task_runner.Task(name: "reference", summary: "regenerate reference/inventory.json", targets: ["reference-write"]),
    task_runner.Task(name: "reference-check", summary: "verify the committed reference inventory is current", targets: ["reference-check"]),
  ],
)

# A hook cannot set the script's bindings, and its environment writes can fail during `par-map`
# (https://github.com/laputa-systems/xsh/issues/266), so it records its signal in a file for the
# deferred `reraise`.
let interrupted = fs.temp_sibling(fp"{env.get_or("TMPDIR", "/tmp")?}/tinysentry-tasks")?
defer task_runner.reraise(interrupted)

on SIGHUP [fs, process, error] {
  interrupted.write("HUP")
  exit 129
}

on SIGINT [fs, process, error] {
  interrupted.write("INT")
  exit 130
}

on SIGQUIT [fs, process, error] {
  interrupted.write("QUIT")
  exit 131
}

on SIGTERM [fs, process, error] {
  interrupted.write("TERM")
  exit 143
}

proc apply(name: Str) {
  task_runner.execute(catalog, root, name)
}

exit task_runner.run_cli(catalog, root, args, apply)?
