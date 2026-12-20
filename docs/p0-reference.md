# P0 reference qualification

Status: reference inventory complete; measurements not collected. P0 is not
closed: the Linux benchmark runs and the deterministic SDK/API/CLI fixture
suite still need end-to-end qualification.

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

`reference/inventory.json` records `measurements.status: "not-collected"`.
Cold acquisition, cached startup/restart and steady-state benchmarks for
errors-only, full and representative devservices runs require identical
Linux hosts with a Docker daemon; the initial x86_64 guest is for functional
qualification. No repeated benchmark trials have been recorded.

## Reproduction

```sh
make test            # pins, locks, inventory invariants, exclusions
make lint            # xsht check + lint over scripts/ and tests/
make reference-check # inventory.json is current
make reference       # regenerate it
```

The launcher pins `xsht` in `scripts/xsh/xsht.lock` alongside XSH. Both and the
Buildlib module archive are fetched once by the pinned bootstrap and cached
under `~/.cache`.
