##! TinySentry task catalog. Run it with `bootstrap/buildlib-tasks`.

use task_runner

let root = process.script_path()?.resolve()?.parent().parent()

let actions = [
  ["full-seed", "full", "seed"],
  ["full-restore", "full", "restore"],
  ["full-init", "full", "init"],
  ["errors-init", "errors", "init"],
  ["up", "errors", "up"],
  ["stop", "errors", "stop"],
  ["status", "errors", "status"],
  ["full-backlog", "errors", "backlog"],
  ["qualify", "errors", "qualify"],
  ["reference-up", "reference", "up"],
  ["reference-stop", "reference", "stop"],
  ["reference-qualify", "reference", "qualify"],
]
let runtime_steps = [task_runner.Step(
  name: row[0], needs: [], resources: ["docker"], effects: [.Network, .Write],
  action: .Argv(["sh", "scripts/xsh/run", "scripts/reference/runtime.xsh", row[1], row[2]])
) for row in actions]
let runtime_tasks = [task_runner.Task(name: row[0], summary: row[1] + " " + row[2], targets: [row[0]]) for row in actions]

let image_steps = [task_runner.Step(
  name: "full-" + action, needs: [], resources: ["docker"], effects: [.Write],
  action: .Argv(["sh", "scripts/xsh/run", "scripts/reference/images.xsh", action])
) for action in ["pack", "load", "pack-upstream", "load-upstream"]]

let observer_steps = [task_runner.Step(
  name: action, needs: [], resources: ["docker"], effects: [.Network, .Write],
  action: .Argv(["sh", "scripts/xsh/run", "scripts/reference/benchmark.xsh", action])
) for action in ["live-destination", "live-probe", "live-check"]]

let concurrency_steps = [task_runner.Step(
  name: "full-" + mode, needs: [], resources: ["docker"], effects: [.Write],
  action: .Argv(["sh", "scripts/xsh/run", "scripts/reference/concurrency.xsh", mode])
) for mode in ["inline", "standard", "compact"]]

let catalog = task_runner.Catalog(
  steps: [
    @runtime_steps,
    @image_steps,
    @concurrency_steps,
    @observer_steps,
    task_runner.Step(name: "capture-traffic", needs: [], resources: [], effects: [.Write],
                     action: .Argv(["sh", "scripts/xsh/run", "scripts/reference/capture.xsh"])),
    task_runner.Step(name: "recover-taskbroker", needs: [], resources: ["docker"], effects: [.Network, .Write],
                     action: .Argv(["sh", "scripts/xsh/run", "scripts/reference/benchmark.xsh", "recover-taskbroker"])),
    task_runner.Step(name: "traffic", needs: [], resources: ["docker"], effects: [.Network, .Write],
                     action: .Argv(["sh", "scripts/xsh/run", "scripts/reference/benchmark.xsh", "traffic"])),
    task_runner.Step(name: "sustain", needs: [], resources: ["docker"], effects: [.Network, .Write],
                     action: .Argv(["sh", "scripts/xsh/run", "scripts/reference/benchmark.xsh", "sustain"])),
    task_runner.Step(name: "observe", needs: [], resources: ["docker"], effects: [.Network, .Write],
                     action: .Argv(["sh", "scripts/xsh/run", "scripts/reference/benchmark.xsh", "observe"])),
    task_runner.Step(name: "standard-population", needs: [], resources: ["docker"], effects: [.Network, .Write],
                     action: .Argv(["sh", "scripts/xsh/run", "scripts/reference/suite.xsh", "standard-population"])),
    task_runner.Step(name: "compact-population", needs: [], resources: ["docker"], effects: [.Network, .Write],
                     action: .Argv(["sh", "scripts/xsh/run", "scripts/reference/suite.xsh", "compact-population"])),
    task_runner.Step(name: "compare-population", needs: [], resources: [], effects: [],
                     action: .Argv(["sh", "scripts/xsh/run", "scripts/reference/compare.xsh"])),
    task_runner.Step(name: "dev-trace", needs: [], resources: [], effects: [],
                     action: .Argv(["sh", "scripts/xsh/run", "scripts/reference/dev.xsh", "trace"])),
    task_runner.Step(name: "dev-test", needs: [], resources: [], effects: [],
                     action: .Argv(["sh", "scripts/xsh/run", "scripts/reference/dev.xsh"])),
    task_runner.Step(name: "editable-test", needs: [], resources: ["docker"], effects: [.Write],
                     action: .Argv(["sh", "scripts/xsh/run", "scripts/reference/editable.xsh"])),
    task_runner.Step(name: "compact-prime", needs: [], resources: ["docker"], effects: [.Network, .Write],
                     action: .Argv(["sh", "scripts/xsh/run", "scripts/reference/guest.xsh", "compact-prime"])),
    task_runner.Step(name: "compact-first", needs: [], resources: ["docker"], effects: [.Network, .Write],
                     action: .Argv(["sh", "scripts/xsh/run", "scripts/reference/guest.xsh", "compact-first"])),
    task_runner.Step(name: "compact-parity", needs: [], resources: ["docker"], effects: [.Network, .Write],
                     action: .Argv(["sh", "scripts/xsh/run", "scripts/reference/guest.xsh", "compact-parity"])),
    task_runner.Step(name: "compact-mixed", needs: [], resources: ["docker"], effects: [.Network, .Write],
                     action: .Argv(["sh", "scripts/xsh/run", "scripts/reference/guest.xsh", "compact-mixed"])),
    task_runner.Step(name: "compact-guest", needs: ["full-compact", "prefork-prepare"], resources: ["docker"], effects: [.Network, .Write],
                     action: .Argv(["sh", "scripts/xsh/run", "scripts/reference/guest.xsh", "compact"])),
    task_runner.Step(name: "full-guest", needs: [], resources: ["docker"], effects: [.Network, .Write],
                     action: .Argv(["sh", "scripts/xsh/run", "scripts/reference/guest.xsh"])),
    task_runner.Step(name: "prefork-prepare", needs: [], resources: ["docker"], effects: [.Write],
                     action: .Argv(["sh", "scripts/xsh/run", "scripts/reference/prefork.xsh"])),
    task_runner.Step(name: "compact-up", needs: ["full-compact", "prefork-prepare"], resources: ["docker"], effects: [.Network, .Write],
                     action: .Argv(["sh", "scripts/xsh/run", "scripts/reference/suite.xsh", "compact-up"])),
    task_runner.Step(name: "compact-stop", needs: [], resources: ["docker"], effects: [.Write],
                     action: .Argv(["sh", "scripts/xsh/run", "scripts/reference/suite.xsh", "compact-stop"])),
    task_runner.Step(name: "compact-test", needs: [], resources: ["docker"], effects: [.Network, .Write],
                     action: .Argv(["sh", "scripts/xsh/run", "scripts/reference/suite.xsh", "compact-test"])),
    task_runner.Step(name: "prefork-up", needs: ["prefork-prepare"], resources: ["docker"], effects: [.Network, .Write],
                     action: .Argv(["sh", "scripts/xsh/run", "scripts/reference/suite.xsh", "prefork-up"])),
    task_runner.Step(name: "prefork-test", needs: [], resources: ["docker"], effects: [.Network, .Write],
                     action: .Argv(["sh", "scripts/xsh/run", "scripts/reference/suite.xsh", "prefork"])),
    task_runner.Step(name: "snuba-prepare", needs: [], resources: ["docker"], effects: [.Write],
                     action: .Argv(["sh", "scripts/xsh/run", "scripts/reference/snuba.xsh"])),
    task_runner.Step(name: "kafka-test", needs: [], resources: ["docker"], effects: [.Write],
                     action: .Argv(["sh", "scripts/xsh/run", "scripts/reference/kafka.xsh"])),
    task_runner.Step(name: "worker-test", needs: [], resources: ["docker"], effects: [.Write],
                     action: .Argv(["sh", "scripts/xsh/run", "scripts/reference/suite.xsh", "workers"])),
    task_runner.Step(name: "full-test", needs: [], resources: ["docker"], effects: [.Network, .Write],
                     action: .Argv(["sh", "scripts/xsh/run", "scripts/reference/suite.xsh", "test"])),
    task_runner.Step(name: "envelopes", needs: [], resources: ["receiver"], effects: [.Network, .Write],
                     action: .Argv(["sh", "scripts/xsh/run", "scripts/reference/envelopes.xsh"])),
    task_runner.Step(name: "xsh-test", needs: [], resources: ["xsh-cache"], effects: [.Write],
                     action: .Argv(["sh", "scripts/xsh/run", "xsht", "test"])),
    task_runner.Step(name: "xsh-check", needs: [], resources: ["xsh-cache"], effects: [.Write],
                     action: .Argv(["sh", "scripts/xsh/run", "xsht", "check", "tasks/", "scripts/", "tests/"])),
    task_runner.Step(name: "xsh-lint", needs: ["xsh-check"], resources: ["xsh-cache"], effects: [.Write],
                     action: .Argv(["sh", "scripts/xsh/run", "xsht", "lint", "scripts/", "tests/"])),
    task_runner.Step(name: "reference-write", needs: [], resources: ["xsh-cache"], effects: [.Write],
                     action: .Argv(["sh", "scripts/xsh/run", "scripts/reference/inventory.xsh", "--write"])),
    task_runner.Step(name: "reference-check", needs: [], resources: ["xsh-cache"], effects: [.Write],
                     action: .Argv(["sh", "scripts/xsh/run", "scripts/reference/inventory.xsh", "--check"])),
  ],
  tasks: [
    @runtime_tasks,
    task_runner.Task(name: "capture-traffic", summary: "capture synthetic SDK envelopes offline", targets: ["capture-traffic"]),
    task_runner.Task(name: "recover-taskbroker", summary: "pause Taskbroker and verify assignment recovery during replay", targets: ["recover-taskbroker"]),
    task_runner.Task(name: "traffic", summary: "measure and reconcile captured traffic", targets: ["traffic"]),
    task_runner.Task(name: "sustain", summary: "verify five minutes of mixed replay at 10, 20, 30, 50 or 100 envelopes per second", targets: ["sustain"]),
    task_runner.Task(name: "observe", summary: "verify a trial summary on a separate observer", targets: ["observe"]),
    task_runner.Task(name: "live-destination", summary: "prepare a private observer project descriptor", targets: ["live-destination"]),
    task_runner.Task(name: "live-probe", summary: "trace one Django operation to the isolated observer", targets: ["live-probe"]),
    task_runner.Task(name: "live-check", summary: "verify the probe error, spans and profile", targets: ["live-check"]),
    task_runner.Task(name: "standard-population", summary: "exercise real SDK behavior on standard", targets: ["standard-population"]),
    task_runner.Task(name: "compact-population", summary: "exercise real SDK behavior on compact", targets: ["compact-population"]),
    task_runner.Task(name: "compare-population", summary: "compare standard and compact observations", targets: ["compare-population"]),
    task_runner.Task(name: "dev-trace", summary: "test native Sentry trace computations", targets: ["dev-trace"]),
    task_runner.Task(name: "dev-test", summary: "test editable Sentry and Snuba sources", targets: ["dev-test"]),
    task_runner.Task(name: "editable-test", summary: "exercise isolated source overlays", targets: ["editable-test"]),
    task_runner.Task(name: "compact-prime", summary: "prepare the local integration account", targets: ["compact-prime"]),
    task_runner.Task(name: "compact-first", summary: "resolve a fresh SDK error to its issue", targets: ["compact-first"]),
    task_runner.Task(name: "compact-parity", summary: "verify login, cron recovery and source maps", targets: ["compact-parity"]),
    task_runner.Task(name: "compact-mixed", summary: "verify five minutes of mixed SDK traffic", targets: ["compact-mixed"]),
    task_runner.Task(name: "compact-guest", summary: "qualify the shared full profile in an 8 GiB guest", targets: ["compact-guest"]),
    task_runner.Task(name: "full-guest", summary: "qualify SDK persistence under a whole-guest budget", targets: ["full-guest"]),
    task_runner.Task(name: "full-inline", summary: "use inline Arroyo tasks and one web worker", targets: ["full-inline"]),
    task_runner.Task(name: "full-standard", summary: "restore the standard Sentry configuration", targets: ["full-standard"]),
    task_runner.Task(name: "full-pack-upstream", summary: "archive the pinned upstream images", targets: ["full-pack-upstream"]),
    task_runner.Task(name: "full-load-upstream", summary: "load upstream images on an empty daemon", targets: ["full-load-upstream"]),
    task_runner.Task(name: "compact-up", summary: "start shared Sentry and Snuba workers", targets: ["compact-up"]),
    task_runner.Task(name: "compact-stop", summary: "stop the compact profile in dependency order", targets: ["compact-stop"]),
    task_runner.Task(name: "compact-test", summary: "test shared Sentry and Snuba workers", targets: ["compact-test"]),
    task_runner.Task(name: "prefork-up", summary: "start the full profile with shared Sentry consumers", targets: ["prefork-up"]),
    task_runner.Task(name: "prefork-test", summary: "test the shared consumer profile", targets: ["prefork-test"]),
    task_runner.Task(name: "snuba-prepare", summary: "prepare the Snuba exec experiment", targets: ["snuba-prepare"]),
    task_runner.Task(name: "full-pack", summary: "archive the three local images", targets: ["full-pack"]),
    task_runner.Task(name: "full-load", summary: "load and verify the local images", targets: ["full-load"]),
    task_runner.Task(name: "kafka-test", summary: "compare Kafka heap settings with ordered replay", targets: ["kafka-test"]),
    task_runner.Task(name: "worker-test", summary: "compare taskworker concurrency in the full profile", targets: ["worker-test"]),
    task_runner.Task(name: "full-test", summary: "run upstream integration tests", targets: ["full-test"]),
    task_runner.Task(name: "envelopes", summary: "check real SDK envelopes locally", targets: ["envelopes"]),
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
