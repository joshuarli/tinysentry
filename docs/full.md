# Feature-complete Linux experiment

Use a dedicated disposable x86_64 Linux VM as in [the setup guide](errors.md).
Use synthetic data only. The upstream suite creates an administrator with
a public test password. Keep the VM and its Docker socket isolated. The
commands below assume the same user can run Docker and access the checkout.

## Start from scratch

```sh
mise run setup
mise run sdk-setup
make full-init
mise run full-deps
make up
make status
make full-test
make qualify
make stop
```

Choose one initialization command on an empty guest. The stored profile
controls later commands. Editing the environment file cannot convert an
existing installation. The full overlay adds 25 services to the 28 shared
ones. The initializer creates a separate profiles bucket alongside the
nodestore. Bucket expiration and retention still need qualification.

The test runner uses the pinned upstream pytest suite unmodified, with
the same Compose files and project as the lifecycle commands. Python
dependencies come from the upstream lock. The Node test lock was imported
from the pinned integration package with pnpm 10.34.10. The selection
covers a redirect and frontend asset, Django and Sentry caches, error
ingestion, cleanup processes, transactions with spans and profiles,
user feedback, metrics and logs. The checks for nonempty datasets do
not validate every field. The separate SDK workload verifies event IDs,
grouping, release search and persistence across restart.

## Cache PostgreSQL migrations

Use `make full-seed` in place of `make full-init` to build and exercise
the migration cache. This creates a fresh database in the dedicated
PostgreSQL container and runs the pinned Sentry upgrade with repair and
post-upgrade hooks disabled. It checks migration records and rejects
users, projects or project keys before exporting a logical dump. The
temporary database is dropped after export. Restore runs as one transaction
in the empty target database. The normal upgrade checks migrations again,
runs repair and creates the default project and Kafka topics.

Keep the local cache private. It is not a distributable backup. The
SHA-256 index binds a dump to the pinned sources, both base overlays,
initialization code and local image IDs. Integrity checks assume a trusted
local producer and index. The dump excludes the instance configuration
and Relay identity. Keys are generated separately on each initialization.

A fresh disposable installation with the same Docker image cache, pinned
source archive under `.work/tmp` and `.work/tmp/pg-seeds` can use
`make full-restore`. Keep the bootstrap caches too. Restore refuses a
missing or incompatible dump, an existing instance directory or existing
project volumes. It skips image builds and still bootstraps Snuba and
Kafka. Never copy live database directories. Dispose of partial attempts
with their guest. There is no general backup, upgrade or reset command.

## Resource experiments

Run `sh scripts/xsh/run scripts/reference/memory.xsh tinysentry` as root
in the guest. Compare complete samples with the same running containers.
The output includes PSS by executable, per-service cgroup memory and
cumulative CPU microseconds. Subtract snapshots to estimate service CPU
during an interval. Thread counts and voluntary switches of process
leaders do not measure all wakeups. Reject samples if processes disappear
or containers restart during the interval.

Set `TINYSENTRY_KAFKA=small` for the optional 256 MiB initial and 512 MiB
maximum broker heap. The default leaves upstream JVM settings unchanged.
Upstream also accepts `SENTRY_TASKWORKER_CONCURRENCY`. Change one setting
at a time and keep it set for all lifecycle and integration commands.
Unset it and run `make up` to return to the default. These experiments
require workload, backlog and recovery checks before adoption.

## Qualification results

The x86_64 Linux guest had 10 vCPUs and 20 GiB RAM. Persistent disk
contention led to a volatile copy-on-write overlay for this run. The
capacity limit for that overlay was 14 GiB, separate from the guest RAM
budget. Timing and crash durability remain unqualified. The host was busy.

On the full-seed path the target database was empty during migrations.
The 1,476,267-byte dump restored 775 migration records. The normal Sentry
upgrade reported no pending migrations and created the internal project.
All 53 services reached readiness. The ten selected upstream tests passed.
Four SDK events resolved to issues 3, 3, 4 and 5 before and after restart.
Both release searches returned the expected results. No service needed
SIGKILL in that test. As in the smaller run, the administrative command
logged an SDK 403 while all fixture events resolved. GeoIP data was absent.

The [two samples](../reference/full-services.jsonl) were collected
30 seconds apart after the upstream tests, before the restart test.
Each line gives one service's PSS and cgroup memory in sample order, CPU
time consumed between reads and the executable breakdown at the second
read. Totals were 15,698,543 and 15,624,544 KiB PSS. These are exploratory
observations under different conditions from the original reference.

| Service or group | Second PSS (KiB) |
|---|---:|
| All Python executables, 84 processes | 13,559,681 |
| Sentry taskworker | 1,687,745 |
| Sentry web | 1,074,366 |
| ClickHouse | 710,640 |
| Launchpad taskworker | 600,587 |
| Kafka | 447,084 |

Groups overlap. Executables identify the hosting process, not the language
of every allocation. All 12 Snuba services launched with `rust-consumer`
reported Python executables and together accounted for 2,273,019 KiB PSS.
The full service set used 10,667,609 microseconds of CPU across the interval.
Relay accounted for 3,564,233 of those microseconds. A separate 60-second
Docker event window saw 65 exec creations across 45 services. That count
can include diagnostics and does not isolate health-check CPU cost.

During startup, `jcmd 1 VM.flags` in Kafka reported a 1 GiB initial and
maximum heap. A later `jcmd 1 GC.heap_info` showed 169,609 KiB used heap
and 51,512 KiB used metaspace. Metaspace covers only part of non-heap
memory. ClickHouse reported 181 global threads, 172 active and 153,508,174
bytes tracked in `system.metrics`. At one point PostgreSQL reported four
idle client backends and Valkey reported 146 connected clients. These
counts do not establish redundant pools.

The guest disappeared during the smaller Kafka experiment. No result
from that attempt counts toward the performance gates. The first seed
restore occurred during initialization. A second offline installation,
instance-key isolation and the time to first queryable issue remain open.

## Isolated Kafka comparison

Use a dedicated Linux guest with a rootful Docker daemon. The sampler
needs access to the broker process's `smaps_rollup`. Reuse the local
pinned broker image or prefetch it from the repository root.

```sh
docker pull "$(jaq -r '.services.kafka.image' oci/errors.json)"
make kafka-test
```

The probe reads the broker definition from the pinned Compose snapshot,
substitutes its locked image, and applies the optional heap overlay on
the smaller side. It creates a new Compose project with isolated volumes
for each trial. It produces 2,048 numbered records in a single partition.
Each record contains a decimal sequence number, a colon and 512 bytes of
repeated text. Three seconds after the producer exits, it samples the
broker JVM's process PSS and checks the maximum heap with `jcmd`. It stops
the broker, rejects an unexpected exit status, restarts it and compares
the consumed records with the original stream in order. Successful trials
remove their own containers and volumes. Dispose of the guest on failure.

The comparison alternates which heap runs first in five consecutive
pairs. It measures a small burst on an otherwise isolated broker. It
does not measure sustained ingestion, backlog recovery or the full
stack's resource usage.

On Ubuntu 24.04 ARM64 with three virtual CPUs and 3 GiB of RAM, the
[ten trials](../reference/kafka-arm64.json) replayed all records after
restart. Median JVM PSS was 376,968 KiB with the default heap and
313,732 KiB with the smaller heap. Within pairs the reduction ranged
from 15.0% to 17.6%. This result supports testing the smaller heap in
the full profile. The default remains unchanged.
