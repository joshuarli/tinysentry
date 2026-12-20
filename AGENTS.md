# Working with this repository

TinySentry is a compact, reproducible single-node distribution of real Sentry.
The campaign roadmap, gates and exit criteria live in [README.md](README.md);
this file only records how to work here.

## Public information only

Treat every commit and CI run as public, even while the repository is
private. Use public sources and synthetic data only. Public names such as
Seer may identify exclusions. Do not describe private implementations,
configurations, deployments or relationships.

- Never include private repository names or links, internal hostnames or
  addresses, infrastructure topology, local user paths, customer data,
  credentials, private benchmarks or internal communications.
- Apply this rule to source, documentation, generated inventories, fixtures,
  commit messages, branch names, logs, screenshots and CI artifacts.
- Review the staged diff and generated output before committing. Replace
  private examples with synthetic ones. Omit anything whose public status
  is uncertain.
- If private information enters history, stop publication and notify the
  owner privately. Deleting it from the latest revision leaves older copies.

## Commands

Run everything from the repository root. Use `mise run setup` for developer
tools and `mise run sdk-setup` for the optional SDK workloads. Keep task
dependencies in Buildlib. The [live tests](docs/errors.md) require a dedicated,
disposable Linux Docker guest. Never target a shared daemon.

| Command | What it does |
|---|---|
| `make test` | XSH tests for pins, locks, inventory invariants and exclusions (`xsht test`, roots in `xsht-config.ini`) |
| `make lint` | pinned `xsht check` over `tasks/`, `scripts/` and `tests/`, then `xsht lint` over `scripts/` and `tests/` |
| `make reference` | Regenerate `reference/inventory.json` from `reference/pins.json`, `reference/upstream-facts.json` and `reference/licenses.json` |
| `make reference-check` | Verify the committed inventory is current; fails when regeneration would change it |
| `make clean` | Remove `.work/tmp` scratch only; never touches tracked files |

`make test`, `make lint`, `make reference` and `make reference-check` delegate to
the Buildlib task catalog in `tasks/tasks.xsh` via `bootstrap/buildlib-tasks`.
The first run downloads the pinned XSH runtime, xsht and Buildlib module archive and
needs network access; warm runs are offline.

The [full-profile runbook](docs/full.md) covers `make full-init`,
`make full-seed`, `make full-pack`, `make full-load`, `make full-restore` and the upstream `make full-test`
workload. Never publish generated instance configuration, local image archives or database dumps.

## CI

Verify runs lint, tests and the inventory check. GitHub-hosted Ubuntu is
the default. For a private push to main, the repository variable
`TINYSENTRY_VERIFY_RUNNER` can select a dedicated one-job runner by label.
Set it only when that runner is available and remove it after the run.
Pull requests and public repositories always use the hosted default.
Keep runner identities generic and avoid including host details in logs.

## Rules

- XSH-first: orchestration, generation and checks are XSH run through the
  pinned launcher `scripts/xsh/run` or the Buildlib bootstrap. No Python, Node
  or Bash glue for new logic; shell only for the launchers themselves.
- Pins are authoritative: `reference/pins.json` names exact upstream commits
  and tooling releases. Never use a moving `HEAD` from a local checkout.
- No closed-source or proprietary components: no Seer/AI/ML, private images,
  credentials or customer data. `reference/licenses.json` records exclusions
  and review status; a component without a `verified` status is not cleared
  for redistribution.
- No publication, visibility change, deployment or work-resource rollout
  without explicit owner authorization.
- Scratch under `.work/` only; durable evidence in `reference/` and `docs/`.
  Never commit raw upstream source.
- Measurements only from real runs on identical Linux hosts. Record
  `measurements.status: "not-collected"` rather than inventing numbers.
- Commit verified work with Conventional Commits, one concern per commit.
