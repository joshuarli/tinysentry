# TinySentry

TinySentry explores how to run the self-hosted Sentry stack on a single machine for low-volume workloads and disposable development environments.

> [!WARNING]
> **Strictly experimental. Do not use in production.** Run TinySentry only in an isolated, disposable environment with synthetic data. Resets can destroy data, and restored snapshots can reuse credentials and instance identities.

**Personal project.** I work at Sentry. I maintain TinySentry in my personal capacity and speak only for myself. TinySentry is unofficial. My employment does not imply that Sentry sponsors, endorses, or supports this project. Nothing here represents a commitment by Sentry. All trademarks belong to their respective owners.

**No warranty or support.** TinySentry and its documentation are provided **as is**, without warranties or conditions of any kind, express or implied, to the fullest extent permitted by law. No maintenance, security updates, or support are promised. You assume the risks of using or redistributing TinySentry.

**Limitation of liability.** To the fullest extent permitted by law, neither the author nor any contributor is liable for any damages arising from the use of, or inability to use, TinySentry, including data loss, credential exposure, service interruptions, or financial losses. Sections 7–9 of the [Apache License 2.0](LICENSE) govern these terms for TinySentry's independently authored tooling. Third-party components retain their own licenses.

## Current results

The [synthetic traffic lab](docs/traffic.md) runs the same SDK cases on
standard and compact installations, compares issue grouping and 12 application results, drives a
bounded open-loop replay of captured errors, transactions and logs and
checks application results through the API.
In [one five-minute run](docs/traffic.md#five-minute-result), compact
accepted 10 envelopes/s in 8 GiB. All 3,000 items passed storage and
API checks. [Repeated runs](docs/traffic.md#repeatability-and-failure-analysis)
exposed backlog and drain failures. Maximum sustainable throughput remains
unmeasured. A [separate observer](docs/traffic.md#live-candidate-probe)
verified a compact Django probe's error, database spans and sampled profile.

See the [architecture scorecard, behavioral matrix and release gates](docs/compatibility.md). The [checkout CLI](docs/full.md#compact-lifecycle) selects standard or compact execution on a dedicated guest. [Prepared reset](docs/full.md#prepared-guest-reset) reached a median of 21.02 seconds through SDK issue verification across five resets of the same instance. Two exceeded 30 seconds.

The [feature-complete candidate](docs/full.md) started all 53 upstream services on x86_64 Linux, passed ten upstream integration tests and preserved four SDK events and three issues across restart. A disconnected guest restored all runtime images and both databases with empty Docker and containerd stores. A [12 GiB guest](docs/full.md#12-gib-trials) with swap disabled passed the SDK and restart workload using staged Snuba startup, inline tasks and reduced concurrency. The opt-in [8 GiB experiment](docs/full.md#8-gib-experiment) ran all 53 roles in 23 containers without guest swap. It passed ten upstream tests and recovered a 40-event SDK backlog on both sides of a restart. Sustained throughput and exhaustive behavioral parity remain open. The [errors-only run](docs/errors.md) is the smaller comparison workload.

Use `mise run setup` for developer tooling. Install the SQLite CLI (3.37 or newer) for the receipt tests and on compact guests. The core gates are `make test`, `make lint` and `make reference-check`. For SDK checks run `mise run sdk-setup` and `make envelopes` with Sentry CLI installed. The Docker targets require a dedicated disposable Linux VM.

## Mission

Make Sentry cheap enough to provision per agent, per PR and per developer without sacrificing the behavior that makes an actual Sentry environment useful. Optimize the workload itself, not just its container engine. Preserve upstream interfaces and data semantics, make improvements upstreamable, and avoid permanent forks wherever possible.

- Keep real Sentry, Relay, Snuba and their relevant upstream components; do not build a Sentry-compatible clone.
- Start with the same pinned upstream software and workload as the reference, then remove overhead one change at a time.
- Support a release distribution and editable development environments, with different feature and durability contracts.
- No Kubernetes, mandatory Docker daemon, devservices runtime dependency, install-time compilation or network access on cached startup as the eventual architecture. The primary direction is the [TinySentry Cell](#cell-campaign): one Linux VM running the pinned stack as native processes. OCI execution remains the compatibility and portability backend.
- Keep the project independent of any particular downstream developer environment and private work infrastructure. Adopt public fleet tooling through documented interfaces and reproducible dependencies, not shared private data or credentials.
- Before publishing images, modified binaries or patches, review each component's applicable license, source obligations, notices and redistribution restrictions. Do not assume one license covers the stack. Use synthetic data only; no production credentials, customer data or internal exports in artifacts.

## Public release contract

See the [third-party notices](THIRD_PARTY_NOTICES.md) for the source
tree. The [binary redistribution review](docs/compatibility.md#binary-redistribution)
is still open. Keep generated images, database exports and VM snapshots private.

TinySentry is intended to be an open-source tooling project distributing real, public-source Sentry for self-hosting. Independently authored TinySentry tooling uses [Apache-2.0](LICENSE). Third-party components retain their own licenses. Do not claim the entire current Sentry runtime is OSI-open-source: Sentry and Relay use the Functional Source License (FSL), which becomes Apache-2.0 after its applicable two-year change period. Preserve component-specific upstream licenses and restrictions. See [Sentry licensing](https://open.sentry.io/licensing/), [Relay](https://github.com/getsentry/relay), and [self-hosted documentation](https://develop.sentry.dev/self-hosted/). A strictly OSI-only historical runtime would be a separate profile, not a substitute for current parity.

**No closed-source or proprietary dependencies.** Exclude Seer, other closed-source AI/ML, private application code, proprietary model weights, company-only SDKs, private images/registries, internal services and credentials. Require publicly inspectable source and verified applicable use/redistribution terms for all required components. No hosted proxy or fake backend for omitted features. Optional upstream-supported public integration adapters may remain user-configurable. Follow upstream's self-hosted exclusions, not SaaS-only features.

**Full self-hosted parity is the GA release gate.** Pin a current stable upstream feature-complete release and maintain an exhaustive feature and operational compatibility matrix. Full is the intended default at GA; errors/core are interim or explicit opt-in profiles. Do not cut features to hit performance targets. Include SDK envelopes, issues, grouping, search, symbolication/source maps, projects, authentication/authorization, releases, alerts, traces/EAP, logs, metrics, attachments, feedback, replay, profiles, monitors, uptime and other features actually supported by the pinned release, as well as migrations, backup, restore, retention and documented integrations. Verify real SDK/API/UI paths; record verified, failing, unverified and upstream-excluded cases. Only upstream exclusions or explicit version-specific upstream limitations are out of scope for full parity. Update the matrix on each upstream bump.

**Public release qualification:** inventory source and binary provenance, licenses, notices, SBOMs and redistribution obligations for each artifact and transitive dependency (including base images and fleet tooling). Preserve FSL terms; do not ship unlicensed or restricted components. Check for private URLs, secrets, internal implementation details, proprietary code and data in files, Git history, fixtures, artifacts, CI logs and documentation before publication. Use public-source references and synthetic fixtures only. Keep private integrations and measurements out of this repository. Do not change repository visibility until the owner explicitly authorizes publication after review.

## Fleet engineering and XSH-first execution

Follow the current [fleet standards and workflow](https://github.com/laputa-systems/stuff/blob/main/docs/fleet.md) and [Stuff](https://github.com/laputa-systems/stuff) repository policy; inspect current conventions before scaffolding. Use [buildlib](https://github.com/laputa-systems/buildlib) for build, test, lint, qualification and artifact tasks, with pinned [XSH](https://github.com/laputa-systems/xsh) as the preferred implementation language for lifecycle orchestration, configuration generation, dependency resolution, build recipes, artifact/state operations and CLI glue. Prefer the supported standalone XSH/buildlib bootstrap when qualified; avoid inventing another build framework, introducing Python/Node/Bash glue by default, or requiring Python merely to run buildlib. A minimal bootstrap shim is acceptable only where necessary and tracked for removal.

Use native Rust only for narrow systems primitives that XSH cannot yet express safely or efficiently, with explicit evidence and a thin interface. Retain upstream implementation languages; do not rewrite Sentry/Snuba/Relay merely for fleet compliance. For gaps in XSH or buildlib, reduce to a reproducible case, report/fix it upstream in the owning public project, consume a pinned qualified release and remove any temporary workaround. Do not let an unrelated fleet migration block reference parity. Use portable public dependency acquisition, offline locks, hermetic builds where practical, standard fleet formatting/lint/type/test gates, a layered test pyramid and architecture qualification. No private fleet service is a prerequisite for outsiders to build or run TinySentry.

Before adoption into a public fleet catalog, confirm the repository's publication status and avoid publishing private work relationships. Fleet compliance is a deliverable, not permission to publish or deploy.

## Reference and scope

- [Self-hosted](https://github.com/getsentry/self-hosted): compatibility oracle and distribution baseline. Inspection on 2026-12-19 found 53 service definitions (28 unprofiled, 25 profiled) in its Compose manifest; pin the actual reference commit and verify resolved profiles before benchmarking.
- [Sentry](https://github.com/getsentry/sentry), [Snuba](https://github.com/getsentry/snuba), [Relay](https://github.com/getsentry/relay), [Symbolicator](https://github.com/getsentry/symbolicator), [Taskbroker](https://github.com/getsentry/taskbroker): implementation and upstream contribution surfaces.
- [Devservices](https://github.com/getsentry/devservices): development dependency declarations and compatibility oracle. The cell replaces it as a runtime dependency without reimplementing its general orchestration.
- Downstream developer-environment integrations: evaluate against public devservices contracts and keep consumer-specific implementation and private measurements in the owning repositories.
- [Self-hosted docs](https://develop.sentry.dev/self-hosted/), [Kafka](https://kafka.apache.org/), [ClickHouse](https://clickhouse.com/docs), [PostgreSQL](https://www.postgresql.org/docs/), [Valkey](https://valkey.io/), [OCI specifications](https://opencontainers.org/): primary research starting points. Record exact versions, links, dates and limitations for each experiment.

## Architecture

One typed, versioned manifest resolves the dependency DAG, feature requirements, service configuration, image/binary digests, resource budgets, health probes, migration order and persistence contracts. Prefer generated configuration over another collection of manually synchronized files. Keep it small; do not write a generic orchestration framework.

A lifecycle CLI supervises the real components, enforces readiness (including usable application state, not just open ports), handles cancellation, shutdown and bounded restarts, and exposes useful diagnostic logs. Use XSH and buildlib first for the lifecycle and distribution machinery; use narrowly scoped Rust primitives only where justified by measured or semantic limitations. Reuse existing container tooling and supervised processes before implementing new runtime primitives.

Retain PostgreSQL and ClickHouse initially. Preserve Relay's ingress behavior, Sentry's application and task behavior, Snuba's query and ingestion semantics. Keep the existing broker and caches initially. Consolidate compatible worker processes only with evidence that independent pipeline semantics, failure containment and resource bounds survive.

Proposed CLI contract (illustrative, not implemented):

```sh
tinysentry init --profile errors
tinysentry up --offline
tinysentry status
tinysentry doctor
tinysentry down
tinysentry snapshot
tinysentry restore
tinysentry reset
```

Reset must be explicitly scoped to disposable instance state; never destroy user source, credentials or an existing persistent deployment implicitly. Snapshots and restores must be verifiable, consistent, version-compatible and non-destructive by default.

### Profiles

| Profile | Contract |
| --- | --- |
| errors | SDK envelopes, issue grouping, search, stack traces, projects/auth, release association, supported alerting and retention; explicitly enumerate any omissions. |
| core | Errors plus tracing/EAP, logs, metrics and common developer workflows where supported by the pinned release. |
| full | GA default: all features and operational workflows supported by the pinned feature-complete self-hosted reference; exclude upstream closed-source and SaaS-only capabilities. Publish a feature-by-feature compatibility matrix. |
| dev | Editable Sentry/Snuba/Relay source overlays as needed, existing devservices modes, isolated test databases, synthetic fixtures and rapid reset. Orthogonal to feature profiles. |

Do not call a profile ready just because its web UI loads. Unsupported functionality must be explicit; no silent drops or fake successes.

## Artifact and state model

Split immutable application/runtime artifacts, preinitialized versioned state, and writable instance state. Content-address artifacts by upstream commit, architecture, build inputs, schema and configuration. Pin dependencies and produce provenance, checksums, inventory and repeatable builds. Use official upstream binaries/images where sensible; avoid unnecessary rebuilds and transparent emulation.

Build migration-complete, synthetic seed artifacts offline after acquisition. Use database-native checkpoint/backup mechanisms and a quiescent, coordinated boundary across dependent stores and broker offsets. Never copy active database directories and assume consistency. Regenerate credentials and instance identities on initialization. Test interruption during bootstrap, schema mismatch, rollback or documented restore, disk exhaustion and corrupted artifacts. Never promise arbitrary cross-version database rollback.

For disposable environments, qualify copy-on-write filesystem or provider-native image/volume mechanisms against ordinary compressed artifacts. Separate source/workspace persistence from regenerable runtime data, avoid snapshotting caches/logs unnecessarily, and retain the full user workspace contract. Cached offline boot must require no network fetches, DNS or registry access; fail clearly if an artifact is missing.

## Campaign and gates

Keep an evidence log and a prioritized frontier in this repository. Each phase is independently reviewable; parallelize independent experiments, not mutually dependent changes. Record rejected ideas and results. Do not mark a phase complete without artifacts and reproducible acceptance evidence.

### Cell campaign

The TinySentry Cell is the primary architectural direction. It is one versioned Linux VM that runs the pinned upstream stack as native processes, without Docker or devservices in the execution path. The VM is the isolation boundary. Inside it, each service keeps its own user, process group, resource limit, logs and readiness check. OCI execution remains the compatibility and portability backend.

The P0–P6 gates still define parity and release qualification. Each cell stage must pass the same application checks as the OCI backend it replaces. Deliver the first native cell before specialized builds or development-cell research. C0 and C1 run in parallel and feed C2. C3–C6 run in parallel once C2 exists.

#### C0 — Clean measurement footing

- [ ] Run the traffic generator on a host separate from the system under test. Pin guest CPU, memory and storage, record an idle noise baseline and reject trials whose idle variance exceeds a declared bound. Resolve the I/O contention behind the [backlog and drain failures](docs/traffic.md#repeatability-and-failure-analysis) before claiming any capacity change.
- [ ] Break compact startup and prepared reset down by phase: guest boot, Docker and containerd start, container creation, entrypoints, per-service readiness and application initialization. Attribute steady-state memory to daemons, runtime overhead and application processes. The result bounds what removing Docker can save.
- [ ] Profile CPU and memory per component under traffic-lab replay. C4 specializes only components with a measured share.
- Exit: repeatable baselines on one isolated host pair, and a phase breakdown showing which costs Docker and devservices actually own.

#### C1 — Service manifest

- [ ] Define one XSH service manifest for the pinned release: command, user, environment, dependencies, application-level readiness, resource budget, state paths, ports and profile membership. Every backend reads it. Cover only the services the pinned release ships. Add no general orchestration features.
- [ ] Generate the standard and compact Compose deployments from the manifest and pass the existing OCI gates with the generated output.
- [ ] Give the three locally built images (`tinysentry-web`, `tinysentry-clickhouse` and `tinysentry-cleanup`) content digests the cell can unpack. The overlays in `oci/errors.json` and `oci/full.json` already pin the 15 upstream runtime images by digest. The local images are tracked only by archive checksum.
- [ ] Compare the service-wide `devservices list-dependencies --offline --json` tree against the [mode planner](docs/compatibility.md#development-checks). The pinned command has no mode selector. Resolve missing remote configs, then verify each mode against the development profile.
- [ ] Share the application checks across backends. The parity and population suites share case selection and execution. Worker probes, service identity, shutdown and storage checks still need native implementations.
- Exit: `make test` checks manifest invariants and the devservices oracle, and generated Compose passes the OCI gates.

#### C2 — Native cell

- [ ] Unpack the digest-pinned upstream images into per-service read-only root filesystems, so the cell runs the same bytes as the OCI baseline. Do not rebuild anything or merge userspaces. Keep glibc where upstream uses it. Qualify a merged root filesystem or musl one component at a time, later.
- [ ] Generate the native executor from the manifest. Start with generated systemd units for users, cgroup v2 limits, slices, process groups, restart policy and logs, with XSH owning generation and application readiness. Write a custom supervisor only for a named gap systemd cannot close. Evaluate public fleet VM tooling before adding any VM management.
- [ ] Keep real protocols on loopback with upstream ports and hostnames.
- [ ] Build a reproducible, versioned appliance image containing the guest OS, the root filesystems, the units and the lifecycle CLI. Install no Docker or containerd. Cached boot makes no network requests.
- [ ] Pass the existing compact gates unchanged: `make compact-parity`, SDK issue verification, restart persistence, the ten upstream integration tests and the five-minute mixed replay. Then pass the standard 53-service gates.
- Exit: a native compact cell passes the same gates as compact OCI on the same host, with C0 phase breakdowns for both.

#### C3 — Prepared appliance state

- [ ] Separate the immutable appliance image, migration-complete identity-neutral state and writable instance state. Clone state with XFS reflinks, qcow2 backing chains and the current archives. Compare reset time, bytes written and failure behavior on one host.
- [ ] Regenerate credentials and instance identities after every clone.
- [ ] Keep editable Sentry and Snuba checkouts outside disposable state. Qualify a workspace-sharing mechanism and prove uncommitted edits survive reset.
- [ ] Keep VM memory snapshots optional for same-owner resets. Never require them for provisioning.
- Exit: scorecard reset rows measured on the native cell, distinct identities after every clone and no workspace loss.

#### C4 — Specialized components

- [ ] Tune configuration before compilers: ClickHouse caches, merge concurrency and allocator, PostgreSQL settings and the Kafka JVM.
- [ ] Record each pinned component's upstream build configuration before changing flags. Some optimizations may already apply. ClickHouse compiles some hot paths for several instruction sets, and the official Python images enable PGO and LTO. Measure what remains.
- [ ] Build specialized variants as standalone Buildlib artifacts: ISA levels (x86-64-v3, x86-64-v4, arm64), ThinLTO, and PGO trained on traffic-lab and Snuba query workloads and validated on held-out seeds. Keep a portable artifact, reject unsupported CPUs at startup, store debug information separately and record build cost.
- [ ] Treat every rebuilt binary as a new artifact. Record its provenance and license review in `reference/licenses.json` before using it outside private guests.
- [ ] Measure Unix-domain sockets where both ends support them.
- Exit: each adopted build or setting has a paired measurement on the C0 hosts and passes the parity gates.

#### C5 — Development cell

- [ ] Map representative Sentry and Snuba tests to the services they require, starting from their existing test fixtures. Start only those services.
- [ ] Clone test databases cheaply, for example with PostgreSQL template databases and ClickHouse table clones, and preinitialize workers.
- [ ] Try embedded messaging, local object storage and shared runtimes only behind differential application tests against the native cell. Publish the contract per test class. Send tests that depend on Kafka offsets, rebalances or durability to the native cell.
- [ ] Find the smallest guest for each test class, trying 4, 2 and 1 GiB.
- Exit: under one minute from an edit to passing representative tests in isolated state, with no undeclared behavior change.

#### C6 — Capacity and circular optimization

- [ ] Compare OCI, native cell and development cell on identical workloads on the C0 hosts: throughput, ingest-to-query latency, backlog, drain, CPU, memory, storage amplification, startup, reset and cost per passing test.
- [ ] Qualify 20, 30, 50 and 100 mixed envelopes/s in order, each with three consecutive passes.
- [ ] Harden Taskbroker receipts in parallel: worker loss after a save and before acknowledgement, replay beyond the receipt window and shutdown.
- [ ] Extend the independent observer to bounded, continuous instrumentation without recursive telemetry.
- Exit: a qualified maximum sustainable mixed rate for each backend.

### P0 — Reference qualification

- [x] Establish fleet-compliant XSH/buildlib bootstrap, task graph, test gates and repository conventions; record any upstream blockers. — `bootstrap/buildlib-tasks` + `tasks/tasks.xsh`, `make test`/`lint`/`reference*`; upstream blockers in `reference/pins.json` and [docs/p0-reference.md](docs/p0-reference.md).
- [ ] Qualify the full behavioral parity matrix against the pinned release. The license and source inventory covers dependencies only. — `reference/pins.json`, `reference/licenses.json` (31 components: 10 verified, 20 review-pending, 1 blocked-unpinned); Seer, private configs and SaaS-only features excluded.

- [x] Pin upstream release and devservices revisions; inventory resolved services, processes, images, volumes, topics, tasks, migrations, hard dependencies and feature gates. — self-hosted `26.12.1` (`30b769c5…`), devservices `1.6.1` (`c7a55c15…`); 53 feature-complete / 28 errors-only services, 18 images, 16 volumes, 1 network, 1 exposed port in `reference/inventory.json` (generated from `reference/compose/*.json` and `reference/upstream-facts.json` by `scripts/reference/inventory.xsh`).
- [ ] Measure reference errors-only, full and representative devservices runs on identical Linux hosts; start with x86_64, qualify arm64 without emulation. — `measurements.status: "not-collected"` in the inventory, no invented numbers.
- [x] Exercise real Python and Node errors, issue grouping and restart persistence against the errors-only reference and candidate. See [qualification results](reference/qualification.json).
- [ ] Extend the SDK/API/CLI fixtures and record observable outputs, including asynchronous ingestion and post-processing, issue grouping, queries, task/alert behavior, migrations and relevant test suites.
- [ ] Benchmark cold acquisition separately from cached startup, restart and steady-state operation; report repeated trials, p50/p95, resource limits and failure counts. The initial memory samples are exploratory.
- Exit: pinned reproducible baseline, service graph and compatibility test harness; clear blockers, no invented measurements.

### P1 — Minimal real distribution

- [x] Boot all 53 services through XSH and qualify the initial full-profile API, cache, asset and restart workload. See [results](docs/full.md#qualification-results).
- [x] Implement the first errors-only OCI overlay and XSH lifecycle using upstream software. The [runbook](docs/errors.md) describes the remaining reproducibility limits.
- [x] Initialize from zero images and volumes, migrate, query by release, restart and verify persistence. Exercise cached startup with outbound networking disabled in a separate guest run.
- [ ] Qualify readiness under load, log rotation, in-flight shutdown and diagnostics for interrupted initialization.
- [ ] Validate real Python/Node SDK envelopes, issue/API/UI queries, grouping, release and symbolication workflows, task execution, retention and restart behavior.
- [ ] Keep OCI execution as the portable baseline. Qualify the [native cell](#c2--native-cell) against the same lifecycle and persistence tests. Record user, filesystem, network and resource isolation for each backend.
- Exit: repeatable fresh install, restart and cached offline startup with reference semantic parity for the declared profile.

### P2 — Fast state and development loop

- [x] Create and restore a content-addressed PostgreSQL migration dump before default project creation. Verify migration state, reject corrupt inputs and run the integration workload.
- [x] Reload local builds and restore PostgreSQL and ClickHouse offline after removing project volumes. Verify distinct instance keys and restart persistence.
- [ ] Implement immutable runtime and migration-complete seed artifacts with synthetic data only; qualify snapshot/restore/reset under faults.
- [ ] Separate app source, dependency environment and mutable state; support source overlays, selective rebuilds and migration invalidation.
- [ ] Prove no network required for cached startup and representative integration tests; exercise missing and corrupt artifact failures.
- [ ] Benchmark cold/warm provision, wake, ready, test and reset; include transferred and retained bytes.
- Exit: reproducible offline seeded environment and isolated reset; no state loss or stale-schema false readiness.

### P3 — Infrastructure rationalization

- [ ] Broker: tune upstream JVM Kafka first. Qualify upstream native Kafka where available and appropriate, then evaluate Kafka-compatible alternatives only with licensing and compatibility review. Embedded durable broker is research, not a commitment.
- [ ] Differentially test partition ordering, consumer group rebalance, offsets, commit/replay, duplicates, retention, backpressure and recovery before any broker substitution.
- [ ] Tune PostgreSQL and ClickHouse for constrained single-node workloads while preserving query correctness and durability. Evaluate PgBouncer omission against connection budgets.
- [ ] Evaluate compatible cache consolidation (Memcached/Valkey), local filesystem object storage or a minimal S3-compatible service, optional SMTP, and profile-dependent Symbolicator/Vroom/uptime; test real code paths before removal.
- [ ] Fold cleanup into scheduled lifecycle jobs where safe. Retain proven ingress until an alternative preserves routing, request limits and health semantics.
- Exit: each accepted change improves a measured resource or operational metric without regression. Rejected experiments remain documented.

### P4 — Execution consolidation and upstream engineering

- [ ] Attribute per-process PSS, import costs, idle wakeups, pools and queue contention; identify duplicated runtime cost rather than counting containers alone.
- [ ] Prototype multi-pipeline Snuba Rust consumer execution where feasible; preserve independent groups/offsets, backpressure, supervision and fault domains. Keep independent-process mode.
- [ ] Explore Sentry Python preloading/COW and compatible consumer/task consolidation with safe database connection lifecycle and bounded resource use. Preserve independent execution for upstream SaaS use.
- [ ] Test partial worker death, crashes before/after durable writes and offset commits, stalled partitions, workload saturation and clean shutdown; compare loss, duplicates and latency to reference.
- [ ] Prefer small upstreamable changes with focused regression tests and measured benefit. Keep a patch ledger, owner/review route and removal condition.
- Exit: reproducible memory/CPU reductions with semantic parity and bounded failure behavior; no broad rewrite for its own sake.

### P5 — Downstream developer-environment integration

- [ ] Inventory downstream devservices modes, wake/provision/snapshot behavior, test isolation and current provider constraints; use an adapter, not a wholesale rewrite.
- [ ] Reuse existing devservices dependency descriptions where possible; validate editable source, frontend builds, relevant API/Snuba tests, local SDK traffic and wake/restore.
- [ ] Compare the existing downstream developer environment against TinySentry on equivalent resources and workload. Include end-to-end task completion and actual billed memory/compute/storage/transfer where available.
- [ ] Offer the native cell as an opt-in backend that replaces devservices and Docker where it passes representative workloads. Keep the OCI fallback. Preserve resource isolation, certificates and provider lifecycle contracts.
- [ ] Owner-approved disposable canary only; no production changes or organization-wide rollout without separate authorization. Keep opt-in and immediate fallback.
- Exit: demonstrated improvement in cost per successful engineering task, with developer workflow and test parity and no loss of workspace state.

### P6 — Full feature and operational qualification

- [ ] Require complete verified parity for the pinned upstream feature-complete self-hosted surface and a passing public-release/license/provenance audit before GA; default to full.

- [ ] Expand profiles feature by feature using the compatibility matrix and actual SDKs/APIs/UI.
- [ ] Qualify upgrade paths, backup/restore, retention, alerts, authentication/authorization, isolation, security defaults, resource exhaustion and operator documentation.
- [ ] Test x86_64/arm64 release artifacts and constrained hosts; record support boundaries. Evaluate broader self-hosting only after operational qualification.
- Exit: explicit supported release/profile matrix, repeatable regression and upgrade evidence, artifact provenance and practical operator guide.

## Performance scorecard

These are stretch goals, not evidence or release guarantees. Measure equivalent workloads, configured retention, features and durability on the same host; include all child services and account for shared memory/page cache. Define readiness as a successful end-to-end SDK event visible through the actual API/UI plus ready dependencies. Report aggregate PSS and cgroup memory separately. Report each row for every backend: OCI, native cell and development cell.

| Metric | Initial target | Frontier target |
| --- | ---: | ---: |
| Errors profile idle memory | <= 4 GiB | <= 2 GiB |
| Core profile idle memory | <= 8 GiB | <= 4 GiB |
| Cached warm startup to readiness | <= 15 s | <= 5 s |
| Cached seeded provision to readiness | <= 30 s | <= 10 s |
| Disposable reset | <= 5 s | <= 1 s |
| Idle CPU (one core basis) | <= 2% | <= 0.5% |
| Installed artifact bytes vs matched baseline | -50% | -75% |
| Cached offline readiness | 100% | 100% |

Also report cold download bytes/time, peak memory, sustained throughput, p95/p99 ingest-to-query latency, query latency, backlog drain, disk growth, failed events, duplicates, test throughput and recoverability. No optimization is acceptable if it simply moves costs out of the measured boundary or drops functionality/data. Report tradeoffs; if a goal is structurally unrealistic, revise with evidence.

Downstream north star: cost per successfully completed representative engineering task, including provision, wake, build, test, snapshot storage and teardown. Include throughput and failures, and report both absolute costs and relative changes. Do not extrapolate unverified cloud prices.

## Working rules

- Keep changes small, reproducible and testable offline; use synthetic fixtures and a layered test pyramid, including real integration and crash/recovery tests.
- Record exact commits, configurations, hardware, commands, artifacts, raw measurements, uncertainties and rollback paths. Compare identical feature contracts.
- Prefer eliminating unnecessary work over replacing languages or tools for aesthetic reasons. No silent compatibility shims, mock-only parity claims, unbounded queues, or hidden feature deletions.
- Begin with upstream defaults and use feature gates intentionally. Fail closed on invalid configuration or incompatible state.
- Never transfer private work data into public or personal fleet repositories. Keep experimental work and upstream contributions within authorized scopes. Upstream proposals require normal review and ownership; no inferred approval.
- Track campaign status here.

## Immediate next step

Continue [C0 and C1](#cell-campaign) in parallel. Compare application and
daemon PSS using the [runtime sampler](docs/full.md#execution-and-checks).
Qualify the generated compact and prefork profile overrides on Linux.
Move traffic dispatch to a separate generator host and record an idle
noise baseline. Then rerun the
[five-minute mixed replay gate](docs/traffic.md#qualify-five-minutes-of-mixed-replay)
until it passes three times in a row. Break compact startup and prepared reset down by phase to
bound what removing Docker can save. Alongside that, write the service manifest,
give the local images content digests and generate the compact Compose deployment from
it. As soon as generated Compose passes, bring up the first native
compact cell from the unpacked upstream images.

Keep `make compact-parity` as a regression gate. Continue
[Taskbroker receipt](docs/traffic.md#receipt-qualification) hardening
with worker loss after a save and before acknowledgement. Extend the
[behavioral matrix](docs/compatibility.md) with Replay, native
symbolication and alert delivery. Review source publication and binary
redistribution separately.
