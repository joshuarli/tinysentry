# P0 reference qualification

The [errors qualification](errors.md) covers Python and Node ingestion,
explicit fingerprint grouping, issue retrieval and restart persistence.
The [observations](../reference/qualification.json) cover one x86_64 guest.
Broader parity and scored benchmarks are open.

This document records what was pinned, how the reference artifacts were
derived, and what is still open. Machine-readable evidence lives in
`reference/`; this file is the human-readable summary.

## Pins

`reference/pins.json` is the authoritative pin set. Do not substitute a local
checkout `HEAD`: several local checkouts are ahead of the pinned release.

| Component | Tag | Commit |
|---|---|---|
| getsentry/self-hosted | 26.12.1 | `30b769c563c717b31f47da2a4f8c11748bfff63c` |
| getsentry/sentry | 26.12.1 | `af516a4c77469b3661ccc3f08a8d2756dcad9882` |
| getsentry/snuba | 26.12.1 | `d6e0ef7fedfa18f68f6bb1d8d821bd2ad13a303d` |
| getsentry/relay | 26.12.1 | `0a84f5643df8b6e03f81bb3d7dca847c88a78a2e` |
| getsentry/symbolicator | 26.12.1 | `3e6b2528d297c51658e56d019016613373565ac1` |
| getsentry/taskbroker | 26.12.1 | `258a4deba7b7e45b0f184984068743ce57b5ebd3` |
| getsentry/vroom | 26.12.1 | `a70dda53d63dc1dfa3419e7f64ba0bffdcdaf53b` |
| getsentry/uptime-checker | 26.12.1 | `1f271a53af7cddac9876b3e1e4f532050b8452f6` |
| getsentry/launchpad | 26.12.1 | `249468091d25d528839437ee0352e31b315dc17d` |
| getsentry/devservices | 1.6.1 | `c7a55c15b6c363e286494f8f56c29bf179047ec2` |

Tooling pins: Buildlib standalone release
`release-57aabfcf3b933e810193cf271f84a95f17e5ae0f` (archive SHA-256
`1f8615baa96a37151e284a91aa042fc0869b221b416d874600ab2fa9356f2a3d`) and
XSH release commit `a9b1734fa817c90c79a9cfc93c350408751c9e1e`. Lock rows
live in `bootstrap/buildlib-tasks.lock` and `scripts/xsh/xsh-runtime.lock`;
`tests/reference_test.xsh` asserts the two locks agree on the XSH runtime.

## Method

1. Extracted the pinned self-hosted tag `26.12.1` and devservices tag `1.6.1`
   into `.work/tmp/` (excluded from Git; scratch only).
2. Resolved Compose offline with `docker compose config --format json` from
   the pinned `docker-compose.yml` and `.env` — no daemon required. The
   resolved JSON embeds absolute scratch paths in 13 bind sources and build
   contexts; those were normalized to the `self-hosted/` prefix before
   committing `reference/compose/*.json`.
3. Derived `reference/upstream-facts.json` from pinned sources: `.env`
   defaults (minus the one secret key, recorded explicitly in
   `env_defaults_omitted`), the `install.sh` source order (29 install steps
   plus the 2 `_logging`/`_lib` helpers), feature gates, taskbroker Kafka
   config, Sentry (49) and Snuba (43) Kafka `Topic` enums, migration counts
   (Sentry 177 numbered files, range 1–1294; Snuba 246 across 14 groups),
   and devservices schema/contract plus the 8 public first-party configs.
4. `scripts/reference/inventory.xsh` assembles `reference/inventory.json`
   deterministically from `pins.json`, `upstream-facts.json`,
   `licenses.json` and the three Compose manifests. It fails on count drift,
   missing license records, private/closed-source images, and host paths.
   `make reference` regenerates; `make reference-check` verifies freshness.

## Service graph

`feature-complete` resolves 53 services; `errors-only` and unprofiled both
resolve the same 28. The 25 `feature-complete`-profiled services are:

`ingest-feedback-events`, `ingest-monitors`, `ingest-occurrences`,
`launchpad-taskworker`, `metrics-consumer`, `monitors-clock-tasks`,
`monitors-clock-tick`, `post-process-forwarder-issue-platform`,
`post-process-forwarder-transactions`, `process-spans`,
`snuba-eap-items-consumer`, `snuba-issue-occurrence-consumer`,
`snuba-metrics-consumer`, `snuba-outcomes-accepted-consumer`,
`snuba-profiling-functions-consumer`, `snuba-profiling-profile-chunks-consumer`,
`snuba-profiling-profiles-consumer`, `snuba-replays-consumer`,
`snuba-subscription-consumer-metrics`, `snuba-subscription-consumer-transactions`,
`snuba-transactions-consumer`, `transactions-consumer`, `uptime-checker`,
`uptime-results`, `vroom`.

The 28 unprofiled services are: `attachments-consumer`, `clickhouse`,
`events-consumer`, `kafka`, `memcached`, `nginx`, `pgbouncer`,
`post-process-forwarder-errors`, `postgres`, `redis`, `relay`, `seaweedfs`,
`sentry-cleanup`, `smtp`, `snuba-api`, `snuba-errors-consumer`,
`snuba-group-attributes-consumer`, `snuba-outcomes-billing-consumer`,
`snuba-outcomes-consumer`, `snuba-replacer`,
`snuba-subscription-consumer-eap-items`, `snuba-subscription-consumer-events`,
`symbolicator`, `symbolicator-cleanup`, `taskbroker`, `taskscheduler`,
`taskworker`, `web`.

Per-service `depends_on` conditions, roles, process flags, volumes, ports,
networks, environment keys and healthchecks are in `reference/inventory.json`.
Top-level facts: 16 named volumes, 1 network (`default`), 1 exposed port
(`nginx` `9000:80/tcp`), 18 images of which only 2 are digest-pinned
(seaweedfs, smtp; the ClickHouse base image is digest-pinned as a build arg,
not as the resolved service image).

## Licenses

`reference/licenses.json` holds 31 components: 10 `verified` (the 9 upstream
source repos plus devservices — FSL-1.1-Apache-2.0 except symbolicator
FSL-1.1-MIT, devservices Apache-2.0), 20 `review-pending` (all images,
including base and third-party images whose transitive contents are not yet
reviewed), and 1 `blocked-unpinned` (`sentry-nodestore-s3`, fetched from
unpinned `main.zip`). Exclusions are explicit: Seer and other closed-source
AI/ML, private consumer configs, private registries/credentials, and
SaaS-only features. No image is marked `verified` yet; the inventory's
license gate requires a record per image, not a verified status.

## Blockers

Recorded in `reference/pins.json` and `reference/inventory.json`:

1. `sentry-nodestore-s3-unpinned` — the Sentry image build installs
   `sentry-nodestore-s3` from `main.zip`; observed commit
   `2087f641bd3d1699fc8f984e651c33be0b57aa06`, but the reference cannot
   reproduce that build from pins alone.
2. `mutable-image-tags` — most Compose images use tags without repository
   digests.

## Fleet tooling

The [XSH MIT grant](https://github.com/laputa-systems/xsh/blob/d2497ccc1920fe272f45e266f2b4661c21cf3f44/README.md#license)
explicitly covers the pinned revision. A stale PATH checker rejected
`List.to_queue` in Buildlib's check_graph module and then reported invalid
`settlement.causes` field accesses. The matching checker accepts both the
unmodified Buildlib archive and the task catalog. The catalog is type-checked
with its imports. Lint covers the standalone scripts and tests because the
linter also reports findings from imported third-party modules.

## Measurements

The inventory's `measurements.status` tracks scored benchmark trials. The
[functional run](../reference/qualification.json) includes three exploratory
snapshots per stack, ten seconds apart. The table shows the median of each
series. Readings were taken during different phases of activity on a busy host.
They do not establish idle usage or a performance improvement.

| Linux guest stack | Containers | PSS (KiB) | Cgroup memory (bytes) |
|---|---:|---:|---:|
| Reference errors-only | 28 | 8,260,649 | 8,063,836,160 |
| TinySentry errors-only | 28 | 8,632,412 | 8,047,558,656 |
| Reference feature-complete | 53 | 15,398,053 | 15,179,968,512 |

The errors profiles were sampled after an SDK test and restart. The candidate
shared the guest with full-profile installation work. The full profile was
sampled during upstream test setup. A separate sample series was discarded
when Compose recreated containers. These sums exclude unrelated cgroups.
Cold acquisition, cached startup and steady-state trials still need equivalent
loads, repetitions, resource limits, failure counts and p50/p95 results.

## Reproduction

```sh
make test            # pins, locks, inventory invariants, exclusions
make lint            # xsht check + lint over scripts/ and tests/
make reference-check # inventory.json is current
make reference       # regenerate it
```

The launcher pins `xsht` in `scripts/xsh/xsht.lock` alongside XSH. Both tools and the
Buildlib module archive are fetched once by the pinned bootstrap and cached
under `~/.cache`.

## Behavioral coverage on 26.12.1

The [runbook](errors.md) uses the same SDK workload for both errors-only
stacks. Event IDs are generated by the SDKs. Issue numbers depend on
ingestion order, so compare the grouping relationship across stacks and
require exact ID stability within each stack. The [recorded results](../reference/qualification.json)
are synthetic. Unit tests check their consistency. Reproducing the result
requires the live run.

| Behavior | Upstream errors-only | TinySentry errors-only | Upstream feature-complete |
|---|---|---|---|
| Native SDK submission and event detail | Python and Node | Python and Node | Python error |
| Equal fingerprints coalesce and controls stay distinct | Passed | Passed | Unverified |
| Issues still resolve by ID after stop and start | Passed | Passed | Unverified |
| Release lookup and issue search before and after restart | Passed after full run | Passed | Unverified |
| Transactions, profile and span queries | Outside profile | Outside profile | Passed |
| Node feedback, metrics and log queries | Outside profile | Outside profile | Passed |
| Initial redirect, frontend asset and running cleanup jobs | Unverified | Unverified | Passed |
| Alert delivery, source maps, retention, backup and restore | Unverified | Unverified | Unverified |

The original errors-only run constructed a loopback DSN from the project
key. The full suite exposed a missing public DSN until the URL prefix was
set and the web service restarted. The fixture now requires the public
DSN returned by Sentry and checks its host, project and key.

For the second reference run, we restored `COMPOSE_PROFILES=errors-only`
after stopping the full profile and reused its volumes and configured
URL prefix. We booted with outbound networking disabled and ran
`make reference-up` and `make reference-qualify`. Both sides of the
restart returned issues 1, 1, 2, 3 in fixture order. The release search
returned those three distinct issues and the control returned none.
This run also exercised the release endpoint. The initial errors-only
reference run did not check releases.

The independent clean install began with zero Docker images and zero
volumes on another guest. TinySentry fetched the sources and images,
built web, ClickHouse and cleanup, initialized the databases and created
the internal project without running the upstream installer. On this
guest the generated URL prefix worked without intervention. Both before
and after restart, issue search returned the three expected IDs for
`project:internal release:tinysentry@1.0.0` and no rows for
`project:internal release:tinysentry@0.0.0`.

For the cached offline test, the existing candidate received the same
URL prefix in its configuration. After a clean guest shutdown, QEMU
user networking ran with `restrict=on`. External DNS timed out. With the
same disk and volumes, `make up` started all 28 services. `make qualify`
submitted four new events, resolved three issues and the release, then
verified them again after restarting the stack. The user creation command
logged a background SDK HTTP 403. The fixture events all resolved through
the API. This covers cached operation only.

The upstream stop left three exit codes of 137 after the timeout.
The candidate uses Compose `init: true` for Symbolicator and both cleanup
services. The second candidate stop produced 23 exits of 0 and five of
143. None required SIGKILL. This does not prove in-flight work drained.

### Full reference

The full run upgraded the errors-only reference in place using the same
installer flags. It reused its volumes. All 53 services reached Compose
readiness. Run the following in that disposable self-hosted checkout
after setting the loopback URL prefix. Use uv 0.13.13, Python 3.12 and
Node 22.22.0. The upstream fixtures create a test administrator with
public test credentials. Run only in an isolated VM.

```sh
uv export --frozen --no-emit-project --no-header --no-annotate --output-file ../upstream-requirements.txt
uv venv --python 3.12 ../pytest-env
uv pip sync --python ../pytest-env/bin/python --require-hashes --only-binary :all: --default-index https://pypi.org/simple ../upstream-requirements.txt
npm ci --prefix _integration-test/nodejs --ignore-scripts --no-audit --no-fund
export COMPOSE_PROFILES=feature-complete SENTRY_BIND=127.0.0.1:9000 SENTRY_TEST_HOST=http://127.0.0.1:9000
../pytest-env/bin/pytest -q --tb=short _integration-test/test_01_basics.py -k 'test_initial_redirect or test_asset_internal_rewrite or test_receive_event or test_receive_transaction_events or test_receive_user_feedback_events or test_receive_metrics_events or test_receive_logs_events or test_cleanup_crons_running'
```

Eight passed, six deselected. The pinned upstream tests used sentry-sdk
2.58.0 and @sentry/node 10.58.0. The profile, spans, feedback, metrics
and logs checks wait for nonempty query results. They do not compare
complete payloads or exercise the candidate.

### Devservices probe

Install the devservices commit in `reference/pins.json` with uv into an
isolated Python 3.13 environment. In a disposable checkout of the pinned
Symbolicator revision, set `services.symbolicator.image` in
`devservices/config.yml` to the digest recorded in the qualification file
and prefetch it. The default file names a floating nightly. Passing a
different file with `-c` still selected the nightly for Compose here.

```sh
export DEVSERVICES_DISABLE_SENTRY=1
devservices up --offline
curl --retry 10 --retry-all-errors --retry-delay 1 --max-time 5 -fsS http://127.0.0.1:3021/healthcheck
devservices down
```

This single-service probe returned HTTP 200 and `ok` after an initial
connection reset. The configuration lacks a container health check.
The container exited 137 on shutdown. Multi-service development workloads
and performance qualification remain open.
