# TinySentry compatibility and release gates

TinySentry runs the public self-hosted 26.12.1 stack on a dedicated
Linux guest. XSH controls acquisition, initialization, lifecycle and
qualification. Buildlib defines the runnable tasks. The [reference
inventory](p0-reference.md) pins the comparison and the [runbook](full.md)
describes how to repeat the experiments.

## Execution scorecard

| Path | Demonstrated | Limits |
|---|---|---|
| Standard OCI | 53 independent services, ten upstream integration cases, SDK grouping and restart | Compatibility control. Needs more than the compact guest budget. |
| Compact OCI | 21 independent containers plus 14 Django and 18 Snuba commands under two parents | Experimental. Each parent shares preloaded memory via fork. The web and Snuba APIs remain independent. |
| Whole guest | [Two 8 GiB runs](../reference/guest-8g.json), four vCPUs, no guest swap, 6.05–6.06 GiB post-workload process PSS after restart | Earlier full-profile PSS was about 14.9 GiB under different conditions. No controlled savings percentage. 6 GiB and 4 GiB guests remain open. |
| Offline restore | Verified archives, PostgreSQL dump and ClickHouse schema backup. [Two offline installations](full.md#two-offline-installations-from-one-disk) generated distinct application identities. | The private disk retains OS and Docker identities. Cross-owner provisioning remains open. |
| [Prepared reset](full.md#prepared-guest-reset) | Median 21.02 s through SDK issue verification across five resets of one prepared guest | Three below 30 s. First load took 55.83 s. No new identity on reset. |
| Development | Offline dependency resolution, module overlays and 41 upstream tests from editable checkouts | Multi-service tests, workspace persistence across resets and isolated databases remain open. |

## Behavioral matrix

“Exercised” denotes the specific observation in the last column. It does
not certify the wider feature. Recheck against each new upstream pin.

| Capability | Status | Evidence or required next proof |
|---|---|---|
| Errors, grouping, releases | Exercised | Python and Node SDK payloads, fingerprints, event-to-issue lookup and release search. |
| Mixed SDK workload | Exercised | Five minutes on an 8 GiB guest. Unique error, span trace and log message checks with [live workloads](full.md#live-workloads). |
| Consumer recovery | Partial | [Active mixed traffic](full.md#relay-connection-reuse) survived one replacement each for the Django and Snuba error consumers. A second exit stops the affected group in idle trials. [Three reassignment trials](traffic.md#receipt-qualification) suppressed eight repeated saves while real retries completed. Crashes before acknowledgement, replay beyond the receipt window and pooled crashes remain open. |
| Restart and backlog | Exercised | 40 SDK errors during a taskworker pause, identity and issue checks across a controlled stop/start. |
| UI assets and caches | Exercised | Redirect, asset rewrite, Memcached and Valkey cases. Browser journeys remain open. |
| Transactions and profiling | Partial | Upstream transaction case queries profiles and spans. Verify individual profile contents and correlation. |
| Logs, metrics, feedback | Partial | Upstream ingestion and dataset queries. Existing rows can satisfy some upstream predicates. |
| Authentication | Partial | The [login test](../tests/upstream/test_login.py) observed 401, 200 and 401 for the same project keys endpoint before login, after login and after logout. Session expiry and account recovery remain open. |
| Authorization | Partial | Anonymous project key lookup returned HTTP 401 and the fixture login retrieved the DSN. Cross-project denial, role changes and token scopes remain open. |
| Replay | Open | Upload, segment retrieval, linkage and deletion. |
| Symbolication and source maps | Partial | The [JavaScript test](../tests/upstream/test_maps.py) uploaded release files and verified the original file, function, line, column and source context. Native symbolication remains open. |
| Alerts and task side effects | Open | Verify delivery in an isolated sink and check retries and duplicate suppression. |
| Uptime and cron monitors | Partial | The [cron test](../tests/upstream/test_cron.py) verified both SDK check-in IDs, the environment status and an active incident that cleared on recovery. Missed deadlines and uptime transitions remain open. |
| Retention | Partial | Cleanup jobs run. Verify expiry boundaries, deletion and preservation of recent data. |
| Backup and restore | Partial | Migration seeds restore. Recover populated databases, blobs, identities and offsets together. |
| Upgrades | Open | Migrate a populated prior release and exercise rollback or recovery. |

## Development checks

Run `./tinysentry dev-plan sentry minimal` or
`./tinysentry dev-plan snuba containerized-profiles` to inspect the pinned
mode without starting services. The JSON lists local Compose and supervisor
requirements by owning repository. Each unresolved entry names a remote
repository and mode missing from the inventory. Treat it as required.
The planner follows nested modes and rejects cycles and unknown modes.
It does not certify a test as service-independent. Only the explicit
`dev-test` and `dev-trace` selections below run without service startup.

Run the [synthetic traffic and comparison gates](traffic.md) on disposable
standard and compact guests before accepting a new execution architecture.
Application comparisons cover messages and issue grouping. The live cases
also check attachment metadata, nested spans, logs and three metric names.

Use trusted public Sentry and Snuba checkouts at the commits in
[`pins.json`](../reference/pins.json). Keep them outside the disposable
guest and TinySentry scratch. With the pytest environment installed by
`mise run full-deps`, run the following in the TinySentry checkout.

```sh
export TINYSENTRY_SENTRY_SRC=/workspace/sentry
export TINYSENTRY_SNUBA_SRC=/workspace/snuba
./tinysentry dev-test
```

The command checks both Git revisions and accepts uncommitted edits.
It runs both upstream iterator suites, Sentry math tests and Snuba
class registration tests in a fresh interpreter
with pytest configuration, plugin discovery, conftests and cache writes
disabled. It executes local code with the caller's permissions. Use only
trusted edits. This loop does not start services or exercise Django
database fixtures.

For a repeatable edit check, use two disposable clean checkouts at the
pins. Run once to establish 41 passes. In both `utils/iterators.py`
modules replace every `yield chunk` with `yield chunk[::-1]`. Require
two failures and 39 passes. Start a monotonic timer, replace both edits
with `yield list(chunk)`, and stop after `./tinysentry dev-test` exits
successfully with 41 passes. Repeat the failure and repair five times.
Checkouts and environment setup precede timing.

On a busy Apple Silicon host with Python 3.12.16 the five repair cycles
took 1,235, 1,649, 1,196, 1,335 and 1,742 ms. All met the 60-second
development target. This measures a warm service-independent test loop.
Database-backed integration latency is still unmeasured.

For the native trace subset set `TINYSENTRY_SENTRY_SRC` as above and
`TINYSENTRY_SENTRY_PYTHON` to the absolute interpreter path of an existing
Sentry development environment. Run `make dev-trace` inside a network-isolated
workspace with no live service configuration. The target checks the source
pin and imports only the upstream Django pytest configuration hook with
service validation disabled. It omits service fixtures and Redis teardown.
The caller supplies the sandbox and dependencies. Never extend this shortcut
to tests requiring persistence, request handling or distributed services.

On macOS with network access denied and Python 3.13, 24 cases passed across
`test_process_breakdowns`, `test_build_breakdown_error` and
`test_quantize_range_error`. The full command took 8.98 seconds with a
reported maximum resident set of 324,026,368 bytes (`/usr/bin/time -l`).
Whole-guest memory remains unmeasured for this path. The stripped pytest invocation warned about six
unregistered marks. No database-backed case is included.

On a disposable full instance, `make editable-test` copies the two
`utils/iterators.py` files to temporary paths, then runs the corresponding
pinned images with networking disabled and a read-only root. It verifies
the original chunking order, changes it through a read-only bind mount
of an edited source file and checks the original image in a third process.
Neither running application is modified. This establishes import behavior,
not hot reload or test isolation for a whole source checkout.

In a separate public devservices 1.6.1 checkout, sync the frozen lock
and run the config and list-dependencies tests with integration tests
excluded. The trial passed 41 cases. Under an isolated home directory,
put the pinned Sentry and Snuba `devservices/config.yml` files in separate
directories. Run `devservices list-dependencies --offline --json` in each.
The trial listed 38 and 8 direct dependencies respectively. With the
Snuba directory linked at `~/.cache/sentry-devservices/dependencies/v1/snuba`
inside that home, the Sentry listing resolved four standard, seven
profiling and five metrics dependencies for Snuba. Other uncached
services remain unresolved. This did not start a development stack.

## Candidate upstream changes

* **Sentry initializer.** Expose a supported boundary after Django
  configuration and before opening database connections, Kafka clients or
  worker threads. Run the existing consumer entry point in each child.
  Compare private dirty pages, task effects and rebalance behavior against
  separate CLI processes. Extensions need an explicit fork-safety review.
* **Snuba initialization.** Separate shared dataset and storage setup from
  Click command invocation. Start pools and clients in each child. Test
  replacement, orphan handling and signal delivery for each command family.
* **Independent Snuba Rust consumers.** Keep [selective re-execution](../patches/snuba/reexec.patch)
  independent of the group proposal. Define a versioned consumer configuration
  contract and reject unsupported Python callbacks. Compare all twelve
  commands individually. Three regressed in earlier trials.

For native transformations, start with the pinned Snuba
[group attributes processor](https://github.com/getsentry/snuba/blob/d6e0ef7fedfa18f68f6bb1d8d821bd2ad13a303d/snuba/datasets/processors/group_attributes_processor.py).
It emits one row per snapshot. Compare nullable priority and first
release, first-seen parsing, deletion flags and Kafka timestamp,
partition and offset against the Python result. Search issues needs
a controlled clock for invalid timestamp fallback. Transactions needs
both rejection cases and exact timestamp precision, measurements and
breakdowns. Feed the same serialized messages and metadata to both
implementations and compare emitted rows, drops and errors before
registering any replacement. Removing a Python transformation alone
does not remove the interpreter from startup.

These are local experiments. Independent processes remain the fallback.
No upstream adoption is assumed.

## Publication

The [source notices](../THIRD_PARTY_NOTICES.md) identify the upstream
material and terms for the current source tree. Review each new source
release separately. Enumerate the exact tracked files
and reachable history proposed for publication, check authorship and
rights for patches, fixtures and generated metadata, and reproduce the
build from documented public inputs in a clean environment. Exclude
uncleared material and obtain owner approval before publication. Source
clearance grants no permission to ship runtime images.

Apache-2.0 covers independently authored TinySentry tooling. The
[license inventory](../reference/licenses.json) tracks upstream terms,
including FSL-1.1-Apache-2.0 where applicable. Ten entries are verified,
twenty await review and one remains blocked by an unpinned input.
Keep runtime archives, database state, logs, credentials and memory
snapshots private. Before distribution, resolve each pin, collect
per-image transitive SBOMs, notices and source obligations, and review
modified components separately. Proprietary components remain excluded.

### Binary redistribution

The [Linux image survey](../reference/binary-coverage.json) counts
3,474 package records across the 15 upstream and three locally built
runtime images. Syft returned an empty license list for 1,510 records.
Counts include the same package when present in more than one image.
A nonempty field does not establish license compatibility. The two
additional build inputs in the license inventory need separate review.

To reproduce, work privately from the verified upstream and runtime
OCI archives. Select each Linux amd64 image manifest in turn, checking
its digest against the unpacked blob. Point an isolated OCI layout's
index at that single manifest and use Syft 1.57.2 with
`syft scan oci-dir:./layout --platform linux/amd64 -o syft-json=report.json`
and the default squashed scope. Count `.artifacts` and those entries
where `.licenses` has length zero. Keep raw reports private. This scope
omits deleted layers and can miss vendored or statically linked code.
