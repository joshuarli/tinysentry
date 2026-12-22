# Feature-complete Linux experiment

Use a dedicated disposable x86_64 Linux VM as in [the setup guide](errors.md).
Use synthetic data only. The upstream suite creates an administrator with
a public test password. Keep the VM and its Docker socket isolated. The
commands below assume the same user can run Docker and access the checkout.

For a small VM use the [8 GiB experiment](#8-gib-experiment). The
ordinary `make up` command starts the independent containers.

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

## Cache PostgreSQL and ClickHouse migrations

Use `make full-seed` in place of `make full-init` to build and exercise
the migration cache. Snuba first creates its topics and schema. Before
consumers start, the initializer checks for the pinned 49 tables, 234
logical migration rows and zero reported data rows outside the migration
table. It uses ClickHouse native `BACKUP DATABASE` to export the default
database. These checks apply only at this fresh initialization boundary.
Never capture a running deployment.

The initializer then creates a fresh database in the dedicated
PostgreSQL container and runs the pinned Sentry upgrade with repair and
post-upgrade hooks disabled. It checks migration records and rejects
users, projects or project keys before exporting a logical dump. The
temporary database is dropped after export. Restore runs as one transaction
in the empty target database. The normal upgrade checks migrations again,
runs repair and creates the default project and Kafka topics.

Keep the local cache private. It is not a distributable backup. Each
SHA-256 index binds an archive to the pinned sources, both base overlays,
initialization code and local image IDs. Integrity checks assume a trusted
local producer and index. The dump excludes the instance configuration
and Relay identity. Keys are generated separately on each initialization.

A fresh disposable installation with the same Docker image cache, pinned
source archive under `.work/tmp` and `.work/tmp/pg-seeds` can use
`make full-restore`. Warm the bootstrap caches with
`make test` under the same account that will run the offline commands.
Buildlib checks ownership and permissions. A developer's home directory
does not warm the cache for a separate root invocation. Restore refuses a
missing or incompatible dump, an existing instance directory or existing
project volumes. It skips image builds and runs ClickHouse native `RESTORE`
into an empty database. It verifies the restored schema counts and runs
Snuba bootstrap to reconcile migrations and create Kafka topics. A fresh
broker has no consumer offsets to preserve. Regenerate older
PostgreSQL-only caches with `make full-seed`. Never copy live database
directories. Dispose of partial attempts with their guest. There is no general backup, upgrade or reset command.

### Archive local builds

Run `make full-pack` on the trusted seed producer. It checks the migration
cache against the installed images, then writes a Docker archive for web,
ClickHouse and cleanup in `.work/tmp/pg-seeds`. The printed SHA-256 names
the archive. Record it independently. Keep the image archive, both database
files and their indexes private and together. The archive contains third-party software whose
redistribution has not been cleared.

On a disposable guest with matching architecture and the pinned upstream
images already cached, place the five files in a mode 0700
`.work/tmp/pg-seeds` directory. Supply the trusted digest without the
`.tar` suffix as `TINYSENTRY_RUNTIME` and run `make full-load` before
`make full-restore`. Load checks the archive digest and refuses to
replace any of the three local tags. It rechecks the loaded IDs against
both database indexes. Discard the guest if the check fails. The archive does
not include source, tool caches, external image pins or live volumes.
Skip packing and loading when the original local images are available.

### Start with zero Docker images

Use a dedicated x86_64 Linux guest with Docker Engine's containerd image
store. The tested versions were Docker 29.1.3, containerd 2.2.1 and
Compose 2.40.3. Run `make full-pack-upstream` on the connected producer
after seeding. It uses the local `ctr` client in the Docker namespace to
preserve the canonical names of 15 digest-pinned runtime images. A tag-only
export can leave Compose unable to resolve the locked names offline.
Docker can reuse unpacked layers without storing every compressed blob.
If export reports missing content, fetch the affected canonical image on
the producer with the exact digest from the overlay and retry.

```sh
ctr --address /run/containerd/containerd.sock --namespace moby content fetch --platform linux/amd64 "$PIN"
make full-pack-upstream
```

Keep the printed digest separately. Transfer the resulting
`.work/tmp/offline/<sha256>.tar` privately alongside the five seed files,
the pinned self-hosted commit tarball in `.work/tmp`, this checkout and
the matching XSH and Buildlib caches. The guest still needs the system
tools and, for testing, the SDK and integration dependencies. Use the
same cache owner and private permissions as on the producer. Verify
the transferred files against trusted checksums before use.

Disconnect outbound networking. Confirm the daemon has zero images,
containers and volumes. Set `TINYSENTRY_UPSTREAM` and `TINYSENTRY_RUNTIME`
to the respective trusted archive digests. Run these commands in order.

```sh
make full-load-upstream
make full-load
TINYSENTRY_STARTUP=parallel make full-restore
```

Import rejects a populated image store and checks every resolved upstream
image ID. Dispose of the guest if any import or restore step fails.
This procedure covers runtime images only. Build inputs and permission
to redistribute third-party software remain separate concerns.

### Two offline installations from one disk

Two x86_64 guests initialized separately from one read-only disk. Each
had four vCPUs, 8 GiB, no swap and outbound access blocked. The disk
contained the verified images, migration seeds, source and test tools.
It had no TinySentry installation, Docker containers or volumes. Neither
guest restored a memory checkpoint.

Both restores reported 775 Django migrations. Before test account setup,
each database had zero users, one project key and zero releases. The
Sentry signing key, Relay UUID, Relay public key and project public key
differed in all four comparisons. Within each installation the UUID
stayed the same across the switch to compact execution.

Use a private lab with a single owner for this procedure.

1. Follow the empty-store procedure above through `make full-load`.
   Stage the frozen integration dependencies before disconnecting. Stop
   before `make full-restore`. Shut down the guest and make the disk
   read-only.
2. Create two separate qcow2 overlays with that disk as their backing
   file. Boot each with its own isolated network and no outbound access.
   Check that `docker volume ls -q` and `docker ps -aq` return nothing
   and `.work/tmp/tinysentry` is absent in each checkout.
3. In each guest run `TINYSENTRY_STARTUP=parallel make full-restore`,
   `make stop`, then `./tinysentry identity`. Start compact execution
   with `TINYSENTRY_CHILD_RECOVERY=once` exported for startup and tests.
4. Compare the UUIDs and private, locally computed SHA-256 fingerprints
   of the generated `system.secret-key` line in `sentry/config.yml`,
   `public_key` in `relay/credentials.json` and the single
   `sentry_projectkey.public_key` for project 1. Keep both the values
   and fingerprints out of logs and published results.
5. Run `make compact-parity` twice on the first guest and
   `make compact-test` on the second. Check PostgreSQL for
   `sentry_monitor.slug LIKE 'cron-%'` and
   `sentry_release.version LIKE 'maps-%'`. Both tables had matching
   rows only on the first guest. All four parity cases passed on both
   runs and all ten upstream cases passed on the second guest.

The disk still carries operating system and Docker identities, SSH
configuration and third-party binaries. This checks application identity
generation only. Never distribute this disk or share it across owners.

## Resource experiments

Run `sh scripts/xsh/run scripts/reference/memory.xsh tinysentry` as root
in the guest. Compare complete samples with the same running containers.
The output includes PSS by executable, per-service cgroup memory and
cumulative CPU microseconds. Each program record splits proportional
memory into anonymous, file-backed and shared-memory pages. Linux reports
these in whole KiB, so the sum can be up to two KiB below the total.
Private clean and dirty counts overlap those categories. Never add them
to PSS. A large private footprint alone cannot predict copy-on-write
savings. Subtract snapshots to estimate service CPU
during an interval. Thread counts and voluntary switches of process
leaders do not measure all wakeups. Reject samples if processes disappear
or containers restart during the interval.

Set `TINYSENTRY_KAFKA=small` for the optional 256 MiB initial and 512 MiB
maximum broker heap. The default leaves upstream JVM settings unchanged.
Upstream also accepts `SENTRY_TASKWORKER_CONCURRENCY`. Change one setting
at a time and keep it set for all lifecycle and integration commands.
Stop the stack before switching the broker heap. Unset the variable and
run `make up` to return to the default. These experiments
require workload, backlog and recovery checks before adoption.

On a disposable full installation with the default broker, run
`make worker-test` as root in the guest. The experiment **recreates
taskworker ten times**. Keep other workloads idle. Each pair compares
four children with one, alternating which runs first. After Compose
reports healthy, the probe checks the requested concurrency and waits
eight seconds before reading PSS. It checks that the other 52 container
IDs remain unchanged. Discard incomplete runs and any run with a
service restart. The last trial leaves concurrency at one. Use
`SENTRY_TASKWORKER_CONCURRENCY=1 make full-test` to test that configuration
and `make up` with the variable unset to restore the default.

## Parallel dependencies

Set `TINYSENTRY_STARTUP=parallel` on every command, including initialization
and upstream tests, to try the full-profile startup overlay. It starts
ClickHouse, Kafka, Valkey and Memcached alongside PostgreSQL and object
storage. The existing Compose dependency on PostgreSQL still gates
PgBouncer. Twelve services use a one-second probe interval during startup.
ClickHouse gets a ten-second startup period. Steady-state intervals and
the heartbeat-file checks are unchanged. This does not bypass schema
validation or topic creation. Regenerate caches after changing the
initializer or its inputs.

## Replicated ClickHouse layout

Snuba supports two table layouts. The default `self_hosted` settings use
one ClickHouse server with plain merge tree tables. The distributed
settings create `Replicated*MergeTree` tables, route queries through
`Distributed` tables and run schema changes `ON CLUSTER`. Choose the second
layout to exercise those code paths on one machine:

```sh
TINYSENTRY_CLICKHOUSE=replicated make full-init
make up
```

The choice applies only to `make full-init`. The initializer records it in
the instance directory and later commands read it from there, because
existing tables cannot change engines. The seed, restore, errors-only and
compact commands refuse this layout.

[`oci/replicated-clickhouse.xml`](../oci/replicated-clickhouse.xml) starts
[ClickHouse Keeper](https://clickhouse.com/docs/guides/sre/keeper/clickhouse-keeper)
inside the ClickHouse server, so the profile still has 53 services. It
defines one shard with one replica. This checks replicated and distributed
SQL. It does not test failover, replica lag or multiple shards.
The layout is experimental. On an 8-vCPU, 16 GB x86-64 guest, the pinned
ClickHouse and Snuba images migrated in 179 seconds, against 58 for the
default layout. All 32 replicated tables stayed writable after the server
container was recreated, and Snuba's API returned every inserted row.
ClickHouse used about 110 MiB more memory. The full stack has not been
started or qualified with it.
[`oci/replicated_snuba.py`](../oci/replicated_snuba.py) turns off
`single_node` for every Snuba service.

## Snuba interpreter experiment

Run `make snuba-prepare` after full initialization in a dedicated Linux
guest with `patch` installed. Set `TINYSENTRY_SNUBA=exec` for subsequent
`make up`, `make full-test`, `make qualify` and `make stop` commands.
Stop the stack before changing modes. Leave the variable unset to use
the original image without a bind mount.

The [pinned CLI](https://github.com/getsentry/snuba/blob/d6e0ef7fedfa18f68f6bb1d8d821bd2ad13a303d/snuba/cli/rust_consumer.py)
resolves storage settings and serializes the configuration before calling
the native extension. The experiment applies a source patch to that CLI
from the locked image, checks both file hashes and mounts it read-only in
nine of the twelve `rust-consumer` services. Keep the generated upstream source private.

The current exec overlay waits for those nine heartbeat checks before
starting the Snuba API. Its dependents, including the Django consumers,
cannot overlap the large Python initialization phase of these nine
processes. This adds a startup dependency. One unavailable consumer
can prevent the API from starting. Keep the overlay opt-in for isolated
guests. The original profile retains its existing dependency graph.
The exec overlay gives the API a 45-second startup period so the parallel
profile keeps probing once per second during the observed import delay.
The normal probe interval and HTTP check are unchanged.

Each of the nine consumers mounts a private tmpfs at the image's
temporary directory. The upstream probe deletes a heartbeat file there.
A stopped process can leave a final heartbeat in its container's writable
layer. On one restart, the errors consumer was marked healthy about ten
seconds before the new process logged its consumer start. Discarding that
directory at stop prevents the old heartbeat from releasing the startup dependency. These consumers must keep offsets
in Kafka and must not rely on persistent files in this directory.

The exec overlay also bounds ClickHouse at 2 GiB and sets the upstream
`MAX_MEMORY_USAGE_RATIO` to 0.6. This combination gave the server an
initial limit of 1,288,490,188 bytes. The container limit applies to the
entire ClickHouse cgroup, including page cache. These settings suit the
small synthetic workload. They can be too restrictive for larger queries.
Leave `TINYSENTRY_SNUBA` unset for the original memory policy and
dependency graph.

The patched call preserves the argument list in an anonymous memory file,
then replaces the process with an isolated interpreter. It closes the
descriptor before invoking the same Rust extension. Consumer group,
partition, offset and health-file arguments stay separate per service.
This still runs Python and repeats configuration work at startup. The
[Rust factory](https://github.com/getsentry/snuba/blob/d6e0ef7fedfa18f68f6bb1d8d821bd2ad13a303d/rust_snuba/src/factory_v2.rs)
can fall back to a Python processor. Qualify individual storage processors
and error paths before considering a change to the default.

### Empty-store and consumer trials

In a 10-vCPU, 36 GiB x86_64 guest, Docker and containerd restarted with
new empty data stores on tmpfs. Images, volumes and containers all
counted zero. External IP and DNS access failed before import. The OS,
Docker tools, source archive, bootstrap caches, SDKs and integration
dependencies were staged. This checks daemon independence on the same
guest kernel. A new disconnected OS installation remains untested.

The upstream import took 24 s, local import 17 s and parallel logical
restore 40 s. Relative to restore start, six dependencies started by
4 s and were healthy by 8 s. The Snuba bootstrap container ran from
21 to 27 s and web upgrade from 30 to 41 s (rounded Docker event times).
PostgreSQL had 775 migration records, no users, one project and one key.
The project key, Sentry configuration and Relay identity differed from
the producer. After a manual inspection pause, `make up` took 69 s.
The busy host and manual gaps preclude a provisioning benchmark.

Both taskworker concurrency settings were one throughout. Run the
parallel profile with `SENTRY_TASKWORKER_CONCURRENCY=1` and
`LAUNCHPAD_TASKWORKER_CONCURRENCY=1`. Use `make full-test` and the
memory sampler after each variant. For a Docker daemon configured with
`cgroup-parent=tinysentry.slice`, set `TINYSENTRY_SLICE=tinysentry.slice`
for sampling. This only selects the accounting path.

| Post-suite sample | Nine services (KiB PSS) | Other three (KiB PSS) | All 53 (KiB PSS) |
|---|---:|---:|---:|
| Original Snuba | 1,457,622 | 826,763 | 14,795,519 |
| Re-exec all twelve | 189,813 | 1,905,525 | 14,586,690 |
| Re-exec nine | 189,292 | 873,084 | 13,581,219 |

These three samples predate the additional startup dependency.
Each variant passed ten tests. The first prototype failed because the
CLI loader omitted `__file__`. The corrected patch uses the mounted path.
The all-twelve trial also mounted the patch for group attributes, issue
occurrences and transactions. Each of these retained child processes.
Their combined PSS more than doubled. The checked-in overlay leaves
those three on the original launcher. During the switch back, 50
container IDs stayed unchanged. Samples share state, differ in age
and include warm caches. Repeat with fresh state and sustained traffic
before drawing throughput or long-term memory conclusions. Retire the
patch when the pinned Snuba CLI supports releasing initialization state
while preserving processor selection, supervision and shutdown.

### Why three Rust consumers still need Python

At the pinned Snuba revision, `--use-rust-processor` defaults to true.
The [strategy factory](https://github.com/getsentry/snuba/blob/d6e0ef7fedfa18f68f6bb1d8d821bd2ad13a303d/rust_snuba/src/factory_v2.rs#L229-L327)
also looks up the configured Python processor class in the
[Rust registry](https://github.com/getsentry/snuba/blob/d6e0ef7fedfa18f68f6bb1d8d821bd2ad13a303d/rust_snuba/src/processors/mod.rs).
`GroupAttributesMessageProcessor`, `SearchIssuesMessageProcessor` and
`TransactionsMessageProcessor` have no entry. The fallback
[imports the Python transform](https://github.com/getsentry/snuba/blob/d6e0ef7fedfa18f68f6bb1d8d821bd2ad13a303d/rust_snuba/src/strategies/python.rs#L44-L58)
and [starts an Arroyo pool](https://github.com/getsentry/snuba/blob/d6e0ef7fedfa18f68f6bb1d8d821bd2ad13a303d/snuba/consumers/rust_processor.py#L173-L198).
This explains the child processes. The extra private allocations after
re-exec still need attribution.

An upstream re-exec option should check resolved processors against that
registry before handing off configuration. The flag alone cannot guard
the transition. A standalone binary could call the Rust
[consumer implementation](https://github.com/getsentry/snuba/blob/d6e0ef7fedfa18f68f6bb1d8d821bd2ad13a303d/rust_snuba/src/consumer.rs)
after decoding the same options and resolved storage config. The factory
still links the Python fallback. A Python-free build would need a separate
compile-time boundary and explicit rejection of unsupported transforms.

## Inline Sentry tasks and one web worker

The pinned Sentry `utils/arroyo.py` uses a subprocess pool by default.
`KAFKA_CONSUMER_FORCE_DISABLE_MULTIPROCESSING` skips pool creation,
calls the initializer locally and uses synchronous `RunTask`. This changes
batching and failure isolation. It does not affect every pipeline.
Granian reads its worker count from `SENTRY_WEB_OPTIONS`. Avoid forking
an initialized worker with live database connections or Kafka clients.

```sh
export TINYSENTRY_STARTUP=parallel TINYSENTRY_SNUBA=exec
export SENTRY_TASKWORKER_CONCURRENCY=1 LAUNCHPAD_TASKWORKER_CONCURRENCY=1
make stop
make full-inline
make up
make full-test
make qualify
make full-backlog
make stop
make full-standard
```

Prepare Snuba first as above. The configuration change persists until
reversed. Both commands check the exact template hash, reject custom
configuration and require a stopped deployment. Unset the experiment
variables after stopping to return to upstream settings. In an isolated
guest with Docker configured to use `tinysentry.slice`, set the service
budget before startup with
`systemctl set-property --runtime tinysentry.slice MemoryMax=12G MemorySwapMax=0`.

The [four samples](../reference/consolidation.json) include a final
combined run with inline tasks and one web worker. Process count fell
from 136 to 116 and PSS from 13,581,219 to 10,477,720 KiB relative
to the nine-service trial. The web service had one worker. Events and
attachments each ran without a separate Python worker. The spans
processor retained children. This comparison also changes service
uptime and the cgroup budget. It does not isolate each effect.

All 53 services started and ten tests passed. The taskworker was paused
for 19 seconds during a separate SDK run. Four events resolved to issue
IDs 6, 6, 7 and 8. The same events, groups and release searches passed
after restart. There were no service restarts outside the lifecycle
commands or cgroup OOM kills in the 12 GiB trial. The host OS, daemon
and separately charged tmpfs storage were outside the service limit.

`make full-backlog` pauses the taskworker while ten Python and Node SDK
batches submit 40 errors. After resuming it checks each event payload,
grouping and release queries. The pause cycle took 4,283 ms and subsequent
verification took 15,268 ms including API polling. ClickHouse error rows
and distinct event IDs both increased from 8 to 48. These timings include
client work and do not measure queue latency. Sustained throughput,
partition stalls and duplicate task side effects remain open.

### Eight GiB failed during startup

After a clean stop (48 exits with status 0 and five with 143), the same
configuration started with `MemoryMax=8G` and no swap. The kernel killed
ClickHouse and Snuba. A monitor restored 12 GiB on observing the first
kill. Two OOM kills had occurred by then. ClickHouse and the Snuba
outcomes consumer each restarted once. Compose eventually reported
success under the raised limit. Always inspect `memory.events`, the
actual limit and container restart counts alongside readiness.

ClickHouse still contained 48 distinct error IDs. All ten upstream
tests and another 40-event pause cycle passed after recovery. ClickHouse
then held 89 rows with 89 distinct IDs, including one new upstream test
error. Docker temporarily reported the taskworker unhealthy after the
pause. The next probe returned healthy without a restart. This checks counts and fresh API reads. It cannot establish
exactly-once execution. Internal SDK error reporting also logged failures
to reach the loopback endpoint from inside containers. The external
fixture results do not qualify internal telemetry delivery.

## Copy-on-write image store

The Linux experiment used a disposable guest and a dedicated ext4 disk
for the Docker and containerd data directories. It performed both offline
imports once and verified 18 image IDs, zero containers and zero volumes.
Before initialization it stopped Docker, its socket and containerd,
unmounted the disk and made the origin read-only. Never snapshot a live
store. Keep the origin private, including the daemon identity. Use this
experiment serially inside the same isolated guest.

The guest used the kernel device mapper snapshot target with a separate
sparse loop device for each write layer. The table covered the entire
origin, with 128 sectors per chunk. Mount the resulting snapshot and
bind its two data directories at the same daemon paths. Start containerd
and Docker. Verify the images and empty container and volume lists again
before running `make full-restore` in a fresh instance directory. The
pinned source, tool caches and verified logical database seeds remain
required. This avoids importing layers again. Database restore, creation
of per-instance credentials and application startup still run in full.

For reset, stop the stack and both daemons, unmount the binds and
snapshot, remove the mapping and detach its loop device. Discard the
instance directory with its write layer. Keep the original disk immutable.
Monitor `dmsetup status` for write-layer exhaustion. A full snapshot
invalidates the trial. This is a disposable development experiment with
no recovery guarantee for the write layer.

## Whole-guest qualification

Use a dedicated Linux VM with swap disabled and either 12 or 8 GiB of
RAM assigned to the whole guest. Leave enough disk space for the daemon,
the archives and restore scratch. Start from the stopped full profile.
Set the same experiment variables used by the lifecycle commands.

```sh
TINYSENTRY_GUEST_GIB=12 make full-guest
```

This starts all 53 services, submits the Python and Node events, checks
the issues and release searches, stops the stack and checks the same
data after restart. The command requires an explicit budget. It reads
Linux `MemTotal` and `SwapTotal` at the start, after readiness and after
recovery. The hypervisor setting must be checked separately because
Linux reserves some physical memory. A cgroup limit on a larger guest
does not satisfy the test.

The command rejects any increase in the guest-wide `oom_kill` counter
and checks every project container against the pinned service list.
Containers must report zero restarts, no OOM termination and healthy
status where a health check exists. The container IDs must survive the
controlled stop and start. A historical automatic restart also fails
this check. Use a clean guest per trial. The last JSON line records
readiness time, total time through recovery and available memory at
the two checkpoints. These samples do not measure the minimum free
memory or sustained throughput.

### 12 GiB trials

A fresh Ubuntu 24.04 x86_64 VM had 10 virtual CPUs and 12 GiB RAM.
Linux reported 12,246,116 KiB and zero swap. The hypervisor was busy
and swapped some VM pages. Treat these as guest capacity observations.
They do not establish latency targets or physical host residency.

The disconnected VM loaded 15 upstream images and three local builds
in 64 and 23 seconds respectively. Both clones of the quiescent store
showed all 18 images with zero containers and volumes after two seconds
of snapshot and daemon setup. They generated different Sentry and Relay
configuration. Each restored 775 PostgreSQL migration records. The
portable logical restore remained part of each startup.

The first clone used a disk-backed 4 GiB persistent snapshot and the
previous parallel startup. PostgreSQL became ready after its short
startup probe window. Docker took about 27 more seconds to detect it.
The logical restore took 114 seconds. Startup hit the 420-second timeout
and the guest reported two OOM kills, including a Snuba process.

The second clone used a 2 GiB nonpersistent sparse write layer on
guest tmpfs. PostgreSQL passed its startup probe within a second of
becoming ready. Logical restore took 63 seconds. The nine-consumer
startup dependency was enabled on this clone. Storage, cache state,
host contention and startup order all changed. No single change can
be credited with the result.

The first successful staged SDK restart exposed stale heartbeat files.
After isolating those files, a repeated SDK run failed on ClickHouse
inserts. The upstream 0.3 ratio with no explicit container ceiling gave
a variable effective server limit. One rejected allocation needed
463.72 MiB when the limit was 462.95 MiB. The errors consumer restarted
five times. The operator stopped the stack during API polling. Four
submitted errors had yet to appear in ClickHouse.

The bounded run recreated the failed consumer and ClickHouse container,
preserving Kafka and database volumes. Before the next SDK submission,
all four pending event IDs appeared exactly once in `errors_local`.
The previous restart count belongs to the failed trial. This checks
replay of those particular events, not arbitrary failure windows.

The [bounded guest run](../reference/guest-12g.json) passed with all 53
services, zero automatic restarts and no new OOM kills. The kernel
counter remained at two from the initial failed clone. All nine
consumers logged their new consumer start before Docker reported them
healthy on both starts. Four fresh SDK events grouped into issues
1, 1, 2 and 3 before and after restart. Both release searches passed.
A subsequent `make full-backlog` verified all 40 new events.
ClickHouse held 52 rows and 52 distinct IDs. The taskworker returned
to healthy at the next probe with no automatic restart. The upstream
pytest suite was not staged in this disconnected guest.

Readiness took 51,152 ms from the stopped, initialized instance. Total
time through the restart checks was 140,223 ms. The lowest of 140
one-second `MemAvailable` observations was 855,384 KiB. After recovery,
process PSS was 9,946,295 KiB. The write layer occupied about 296 MiB.
These timings exclude image import, database restoration and initial
configuration. The 8 GiB guest and 30-second provisioning goals remain
open.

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

The first guest disappeared during the smaller Kafka experiment. No
result from that attempt counts toward the performance gates.

## Offline restore

A new x86_64 Linux guest with 10 vCPUs and 24 GiB of RAM started with
zero Docker images and volumes. After acquisition and seed creation,
the runtime archive held 765,990,400 bytes. The PostgreSQL dump held
1,476,510 bytes and the ClickHouse backup held 62,583 bytes. These
figures exclude upstream image and tool caches.

After removing all project containers, volumes and the three local
image tags, the guest rebooted with QEMU user networking restricted.
Both DNS and a direct outbound connection failed. The three reloaded
image IDs matched. The restore retained 775 PostgreSQL migration records,
with no pending migrations. Snuba logged zero completed migration steps
versus 224 during seed creation. The restored database contained one
internal project, one project key and zero users before the tests. The
Sentry secret, Relay credentials and project key differed from the
producer's. Both installations used the same guest disk and Docker layer
cache. See the [later empty-store trial](#empty-store-and-consumer-trials) for the separate daemon test.

In a single exploratory run on a busy host, timing began after loading
the archive. Restore finished at 86 seconds and all 53 services were up
at 146 seconds. At 164 seconds both SDKs had submitted their events and
the API had verified all four events, three issues and release queries.
This bounds the time to the first queryable issue from above. The same
IDs survived restart at 280 seconds. All services exited with status
0 or 143. Taskworker logged an SDK connection failure during shutdown,
so the exit check alone cannot establish complete task delivery.
The 30-second readiness target remains open. All ten upstream tests
then passed offline using cached Python and Node dependencies. The
post-suite PSS sample was 15,731,466 KiB across 143 processes.

## Fresh daemon with upstream images staged

At `f5721f1`, a new 24 GiB guest began with zero Docker images and
volumes. The acquisition step pulled 17 upstream images before networking
was restricted. The separate archive then loaded all three local builds.
The guest restored both databases, started 53 services and passed all ten
upstream tests. The SDK events mapped to 3, 3, 4 and 5. Kafka exited 137
during shutdown under high I/O pressure. Docker did not report an OOM
kill. Qualification stopped before the restart check. An entirely empty
offline image store remains a separate gate.

[Service observations](../reference/offline-startup.jsonl) use milliseconds
from the start of `make full-restore`, with a whole-second origin.
A Docker event stream filtered by project recorded starts and first healthy
transitions. For each service the final start before readiness excludes
one-off bootstrap containers. Eight services have no health check. Restore
completed at 119 seconds and `make up` at 195 seconds. Do not use this
busy-host observation for latency claims.

The memory sample followed the upstream tests. Of 15,607,251 KiB aggregate
PSS, 84 Python processes accounted for 13,568,751 KiB. Private dirty pages
in these processes accounted for 12,971,412 KiB. Native extension memory
is included. These numbers do not identify duplicate contents.

## Full-profile taskworker comparison

The [five pairs](../reference/workers-amd64.json) ran after the offline
suite, on the same x86_64 guest with all 53 services. The broker kept
its 1 GiB heap. The other 52 container IDs remained unchanged and the
ending restart counters were all zero. This measures recently started
workers on an otherwise idle stack. The host was busy.

| Median over five trials | Four children | One child |
|---|---:|---:|
| Taskworker processes | 8 | 5 |
| Taskworker PSS (KiB) | 1,630,489 | 800,579 |
| Whole stack PSS (KiB) | 15,551,260 | 14,723,642 |

Taskworker PSS fell by 50.8–51.1% within pairs. The corresponding
whole-stack medians were 14.83 and 14.04 GiB. The smaller setting
passed the ten upstream tests and preserved four more SDK events,
grouping and release queries across restart. The smaller setting remains
opt-in pending sustained load, queue delay and backlog recovery tests.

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

## Full-profile Kafka comparison

A separate offline run restored four taskworker children and enabled
`TINYSENTRY_KAFKA=small`. The running JVM reported a 256 MiB initial
heap and 512 MiB maximum. Switching in place interrupted the broker.
Thirteen Snuba consumers restarted three times each and taskbroker
restarted once. All 53 services recovered and the ten upstream tests
passed. Four fresh SDK events resolved to issues 1, 1, 2 and 3 before
and after a controlled restart. Release and control searches passed
twice. The consumer restarts occurred during live replacement, before
the workload. They do not establish that heap pressure caused a failure.

After the suite, the JVM reported 185,520 KiB of used heap and 51,993 KiB
of used metaspace. Kafka service PSS was 445,228 KiB, compared with
443,256 KiB in the original offline sample. The samples differ in uptime
and accumulated workload. The isolated ARM64 result does not establish
a full-stack memory reduction. Keep the default for ordinary use.

## Shared Django consumers

Use a dedicated Linux guest with the pinned full profile initialized
and the local web image available. Stage the upstream test dependencies
before disconnecting. Keep the instance and generated files private.

```sh
export TINYSENTRY_STARTUP=parallel TINYSENTRY_SNUBA=exec
export SENTRY_TASKWORKER_CONCURRENCY=1 LAUNCHPAD_TASKWORKER_CONCURRENCY=1
make stop
make full-inline
make prefork-up
make prefork-test
make full-backlog
sh scripts/xsh/run scripts/reference/memory.xsh tinysentry prefork
make stop
make up
```

Prepare the Snuba CLI first with `make snuba-prepare` if needed, before
exporting the mode. For the independent baseline, run `make up` with
the same exports and inline settings, then sample without the final
`prefork` argument. Use `make stop` before switching. The ordinary
`make qualify` and `make full-guest` paths start independent consumers.
Use `make prefork-test` for the shared suite because the upstream fixture
itself runs Compose up. The two suites reject a mismatched running mode.

The experiment mounts a checked, patched copy of the web image's Sentry
initializer and an editable Python module read-only into the events
consumer. The other thirteen services stay stopped. One parent loads
Django through Snuba validation, freezes existing GC objects, then checks
for active threads, database connections and open sockets before forking.
Each child finishes SDK and service setup and invokes the pinned Click
consumer callback with its original arguments and a distinct heartbeat
path. The health check consumes all fourteen files on temporary storage.
Each child retains its own Kafka group, offset policy and commit-log
synchronization. Process-spans still starts its own flusher.

The parent waits for a signal. An unexpected child exit fails the group,
including when the child exits cleanly. TERM or INT requests a coordinated
stop with a 45-second child deadline. Automatic group restart is disabled
so failures remain visible. For recovery, inspect the logs, stop the
profile and run `make prefork-up` again. To revert, stop it and use
`make up`. The group shares a container and failure domain. The pre-fork
checks cannot prove every native library is safe to inherit. Keep this
experiment out of production and retain independent execution as default.

### Shared consumer trial

The [samples](../reference/prefork.json) come from one disconnected
x86_64 Linux guest with 10 vCPUs, 12 GiB of RAM and no guest swap. The
host was busy and used swap. The guest loaded all 18 images into empty
stores and restored the logical database seeds. Both variants used
inline tasks, a single web worker, one worker in each taskworker service,
parallel probes and the nine Snuba re-executions.

The shared run came first in this comparison. Both runs used the same
state, including earlier synthetic traffic. Each started from stopped,
passed all ten selected upstream tests and verified 40 distinct SDK
events in three issues after a taskworker pause. The taskworker was
temporarily unhealthy after the pause. Internal SDK reporting during
test-user creation still returned HTTP 403. The external SDK requests
succeeded. These are snapshots from a single sequence on warm state.
They establish neither sustained throughput nor a memory ceiling.

| After backlog verification | Independent | Shared |
|---|---:|---:|
| Running containers | 53 | 40 |
| Fourteen pipelines including helpers, PSS (KiB) | 3,870,981 | 1,353,844 |
| Same group, private dirty (KiB) | 3,830,452 | 1,124,812 |
| All container processes, PSS (KiB) | 9,985,832 | 8,356,858 |

The fourteen forked workers ranged from 69,347 to 92,115 KiB PSS each
(median 71,976 KiB). These are proportional shares with all workers
present. They do not predict the marginal cost of one additional worker.
The parent accounted for 60,294 KiB and the spans flusher for 261,427 KiB.
The group difference was 2.40 GiB and the stack difference was 1.55 GiB.
Other services varied too, including 419,504 KiB more ClickHouse PSS
in the shared sample.

Sending TERM to the events child produced a clean child exit and group
exit 1. After an explicit group restart, another 40 events passed the
API checks. INT to the parent through Docker produced exit 130. A
subsequent ordinary start restored all 53 containers. The guest OOM
counter stayed at zero. The initial parallel Snuba imports alone can
still push guest usage above 9 GiB before Django starts. The compact experiment below addresses
this peak by sharing Snuba initialization.

## 8 GiB experiment

Use a dedicated 8 GiB x86_64 guest with four virtual CPUs, no swap,
Docker Compose with `!override` support and Docker's init binary.
Install `patch` and the test tools. Initialize the full profile first.
The measured path used the [offline restore](#offline-restore) with
private, verified caches. Stage SDK and upstream integration dependencies
before disconnecting. Do not run the independent profile on a small VM.

```sh
unset TINYSENTRY_SNUBA TINYSENTRY_KAFKA
make stop
make compact-guest
sh scripts/xsh/run scripts/reference/memory.xsh tinysentry compact
make compact-stop
```

Install the guest's `sqlite3` CLI (3.37 or newer) before disconnecting.
Run compact commands as root in the dedicated guest. They need access
to the local Docker volume path for Taskbroker. Compact installs [replay receipts](traffic.md#taskbroker-replay-receipts)
in Taskbroker's local SQLite database. Wait for startup to finish before
sending work. Use `./tinysentry stop --profile compact` and then
`./tinysentry up --profile standard` to return to independent execution.
Switching to standard or inline removes the compact triggers and their
history. Stop producers and drain the queue before switching profiles.

For normal experimental use, `make compact-up` starts the stopped
instance and `make compact-test` runs the ten integration tests.
Both startup targets select the existing inline consumer and single web
worker configuration. Compact enables upstream `SENTRY_AIR_GAP` and
sets `SENTRY_BEACON = False`. The half-hourly model metadata fetch and
hourly installation beacon have separate guards. Either can occupy the
single worker waiting on DNS in a disconnected guest. Beacon-based
update checks are unavailable in compact mode. Block outbound traffic
separately. Both startup targets recognize the previous generated
air-gap configuration and refuse customized Sentry configuration. Keep
`make compact-stop` paired with this profile so the task broker stays
available during worker shutdown. The command checks the pinned set of
23 services after Compose stops them. Each must appear exactly once in
the exited state with code 0 or 143. A missing service, partial
installation or forced exit fails the command even when no containers
are running. Inspect `./tinysentry status` and the affected service logs
before restarting. To restore independent execution on a sufficiently
large host, stop the compact profile and run
`make full-standard` before `make up`.

### Execution and checks

`make reference` derives the prefork and compact profile overrides from the
same consumer groups used for runtime checks. `make reference-check` rejects
drift. Include the matching `oci/*-profiles.yaml` last when inspecting the
merged Compose configuration outside the suite.

On an isolated systemd guest, run
`sh scripts/xsh/run scripts/reference/memory.xsh --runtime tinysentry compact`
as root at readiness, under load and after drain. The additional `runtime`
object reports dockerd, containerd and shim PSS in KiB separately from
application `pss_kib`. The sample requires one shim per running container
and only the expected executables in the two daemon units. Stop other
workloads before measuring. Record guest `available_kib` separately.
Private dirty memory overlaps PSS. Neither should be added to cgroup usage.

The [compact overlay](../oci/compact.yaml) and its
[generated profiles](../oci/compact-profiles.yaml) retain the full profile's
53 roles in 23 containers. Twenty-one remain independent, including
both APIs. The [Django group](#shared-django-consumers) hosts fourteen
pipelines and a second parent hosts eighteen Snuba background commands.
The two groups have separate failure domains. Each uses one process per
pipeline with its own CLI arguments, offsets and temporary heartbeat.
The accepted-outcomes worker gains a heartbeat using its existing CLI
option. No consumer shares a Kafka client with another.

The Snuba parent initializes the pinned storage, entity and dataset
factories once, freezes GC objects and checks for threads and sockets.
The children import their Click commands after fork, including the
three processors that need Python pools. The API can start independently
of those workers. This path replaces the nine-command re-exec experiment
for compact runs. Docker init reaps orphaned grandchildren. An early
trial without it failed at shutdown when the supervisor reaped an
unrecognized PID. A child failure stops its group. Automatic restart
is disabled on both groups to expose failures.

The experiment also sets both taskworker concurrency values to one,
keeps the 2 GiB ClickHouse cgroup with a 0.75 server memory ratio
(1.5 GiB), limits jemalloc arenas and page
retention in Snuba, sets a soft Go memory limit for SeaweedFS and uses
a 128–384 MiB Kafka heap with serial GC. Treat these as a combined
low-volume configuration. Test throughput before increasing load.

The compact overlay also mounts `oci/compact-clickhouse.xml`. Check
`max_compress_block_size` in `system.merge_tree_settings` for 65,536 bytes.
Even four-row inserts can create wide parts for the error table. Reducing
the per-stream compression buffer from 1 MiB limits allocation across
many columns. Check asynchronous insert failures and disk writes alongside
PSS. Smaller blocks can affect compression and read performance.

`make compact-guest` checks the guest's physical memory, swap and
kernel OOM counter. It runs the upstream suite and a 40-event SDK
backlog, waits for the paused taskworker's probe to recover and checks
container identities, health and restart counters. It then checks
shutdown status, restarts the same containers, compares ClickHouse
event IDs and issue assignments, and repeats both workloads. It leaves
the instance running for inspection. The gate uses synthetic data on an
isolated instance with no other writers. The earlier `make full-guest`
continues to require all 53 independent containers.

### Whole-guest results

Two [qualification runs](../reference/guest-8g.json) used the same
initialized x86_64 Linux guest and persistent volumes. The guest had
four vCPUs, 8 GiB assigned, 8,131,744 KiB reported by Linux, no swap
and outbound routes blocked. The host was busy and used swap.
Treat the times as observations. Startup begins with initialized,
stopped containers and ends after readiness and topology checks.
It excludes image import, restore, preparation and first issue lookup.

The first run selected inline execution explicitly. Before the repeat
we stopped the stack and restored the standard Sentry configuration
so Buildlib had to apply the inline settings itself. Both runs used
the same runtime patches. The repeat also checked the Snuba group ID
inside the suite runner.

| Observation | First | Repeat |
|---|---:|---:|
| Initialized startup (s) | 34.777 | 29.342 |
| Process PSS after first workload (KiB) | 6,293,992 | 6,455,042 |
| Process PSS after second workload (KiB) | 6,356,697 | 6,339,782 |
| Lowest sampled MemAvailable (KiB) | 1,537,644 | 1,630,564 |
| Error IDs with unchanged issue assignments across restart | 82 | 164 |
| Guest OOM kills / automatic restarts | 0 / 0 | 0 / 0 |

Sample guest availability separately with `free -k -s 1` around the
gate. These minima can miss subsecond spikes. The PSS totals cover
service processes only. The final per-service sample is a separate
reading just after each gate. On the repeat, the eighteen Snuba
commands and their parent used 905,545 KiB together, and the Django
group used 1,347,874 KiB.

All four workload phases passed the same ten upstream cases and
verified 40 distinct SDK events in three issues through the API.
The database already held 41 errors from a smoke run. Each phase
added one upstream test error and 40 backlog events, leaving 205
distinct rows. The taskworker probe went unhealthy during deliberate
pauses and recovered without intervention. The internal SDK logged
HTTP 403 during fixture user creation and GeoIP data was absent.
These runs cover brief mixed workloads. Sustained throughput, full
behavioral parity and fresh provisioning latency remain unqualified.

After both gates we sent SIGTERM to just the `snuba-errors-consumer`
child using its PID from the current supervisor startup log. The
supervisor detected the unexpected clean exit, stopped its siblings
and exited with status 1. The other 22 containers stayed running.
Web, Snuba API and the Django group remained healthy. Manually
starting the stopped group with `docker start tinysentry-snuba-errors-consumer-1`
restored all heartbeats. `make compact-test` passed all ten cases again
and ClickHouse held 206 distinct errors. This demonstrates manual
recovery. A single child failure still interrupts all eighteen pipelines.

## Compact lifecycle

Run the checkout launcher as the guest operator on the dedicated Linux VM.
`./tinysentry init` runs the full online initializer. For a prepared offline
guest follow [offline restore](#offline-restore) instead. Stop initialization
services with `./tinysentry stop --profile standard` before changing profiles.
The launcher calls the pinned Buildlib tasks and targets the guest's local
Docker socket. Use the same profile when stopping.

```sh
./tinysentry identity
./tinysentry up --profile compact
./tinysentry status
./tinysentry logs snuba-errors-consumer
./tinysentry stop --profile compact
```

After full initialization, `identity` prints the local Relay UUID even
when containers are stopped. It reads this checkout's configuration
without contacting Docker. A fresh restore generates a new UUID. A
checkpoint retains it, and replacing the Relay credentials changes it.
Use this identifier to distinguish installations. It cannot prove which
containers are running or that all credentials differ.

Status includes stopped containers. Logs returns the last 100 lines for
one Compose service. Keep output private. Switching back to
`./tinysentry up --profile standard` restores the standard worker settings
and requires enough memory for independent execution. Use the original
`make up` for customized installations. There is no destructive reset
command. Dispose of the isolated guest to discard state.

### Opt-in child replacement

Set `TINYSENTRY_CHILD_RECOVERY=once` for compact startup and all subsequent
compact operations, including tests. An upstream fixture calls Compose up
again, so mismatched settings can recreate the groups. Default `off`
preserves the original failure behavior.

Each parent can replace each command once in its lifetime. After an exit
it reaps the child, checks for remaining members of its process group,
removes stale heartbeat state and forks the same command from the parent.
A repeated failure or a surviving process group stops the whole group.
With replacement enabled, a crash triggers an immediate SIGTERM to
surviving members of the child's group. During shutdown, pooled workers
can finish just after their parent. Once all direct children exit,
the supervisor gives their groups up to two seconds in total to drain
within the existing 45-second deadline. It sends SIGTERM to remaining
groups and reports failure. A descendant that ignores SIGTERM or creates its
own session can still require container teardown. On Linux, run
`python3 -B -m unittest -v tests.test_prefork` from the repository root
to exercise real forks, replacement exhaustion, disabled recovery,
pool survival and shutdown without Docker.
Shutdown signals take priority over pending launches. Thread and socket
checks run before every fork. This cannot prove safety for native extensions
or descendants that detach from the process group. There is no replay or
exactly-once guarantee. Monitor replacement messages even if Docker shows
zero restarts.

### Live workloads

The compact parity gate runs both scheduled tasks in a fresh interpreter
in the taskworker container and checks that neither reaches its external
request helpers. Run `make compact-parity` on an isolated, running 8 GiB compact guest
after `mise run full-deps`. The upstream fixture creates or updates the
test administrator. The suite checks that the project keys endpoint
returns 401 for an anonymous request and 200 while signed in. All probes
share the upstream login. Session teardown logs out and requires 401
from the previously authenticated client. The cron probe submits a failed
check-in followed by a successful one and waits for each ID, environment
transition and the corresponding opening and closing of an incident.
The source map probe uploads a synthetic release, script and map, then
resolves a JavaScript frame by event ID. The minified frame must point
inside the function. The fixture maps the throw at line 1, column 14 to
`originalFunction` at line 2, column 3 of `original.js`. The start of
the declaration is outside the named scope and can retain the minified
function name. These probes leave data behind, including a scheduled
monitor. Discard the test guest after use. Keep
this workload separate from empty-state and timing trials.

Install the upstream integration dependencies first. From a running compact
guest with 8 GiB and no swap, run `make compact-prime` before saving an
instance with empty error storage. This sets up the upstream test user and
checks authenticated DSN retrieval. Run `make compact-first` after waking
the guest to log in again without repeating account setup, generate a unique
SDK exception and resolve the returned event ID through the issue API.
Use `make compact-mixed` for a five-minute run. Every five seconds it
submits a transaction, log and error, including both endpoints of the
interval. It checks the 61 unique errors, common fingerprint grouping,
trace IDs in the spans dataset and unique messages in the logs dataset.
Run alone on a disposable instance. The tests use the upstream local
administrator fixture and query up to 100 results per dataset between
the start of this run and readback. The former one-hour window timed
out on spans after a second workload populated the same guest, even
though ClickHouse had 61 distinct new traces. Keep the guest clock
stable during the test.
The final readback verifies eventual visibility. It cannot establish
per-event tail latency.

### Five-minute trial and fault containment

On a fresh four-vCPU 8 GiB guest with outbound access blocked, the
first SDK probe created one error. The mixed workload then passed in
336.945 seconds including setup and readback. ClickHouse contained 62
distinct error rows, 61 transactions and 122 analytics items. All 23
containers kept their IDs, guest swap and OOM kills were zero and the
post-run sample reported 101 processes, 6,058,104 KiB aggregate PSS
and 6,583,975,936 cgroup bytes. The minimum of 355 one-second samples
around the run was 1,698,304 KiB available. The host was busy. The
isolated edit tests ran concurrently during part of the trial.

To repeat the failure trial, enable replacement before startup. Record
the parent launch lines and current container IDs. Inside each container,
send SIGTERM to the current child named `events-consumer` or
`snuba-errors-consumer` respectively. Check that only the two selected
commands have a second launch, then recheck health and submit a fresh
SDK event. In this trial the other 30 pipelines had no new launch lines.
Both replacements regained healthy group status, the SDK issue lookup
passed and there were 63 distinct errors. Terminating those replacement
children again exhausted the budget. Both groups exited with status 1,
21 containers stayed up and both APIs stayed healthy. The trial used
idle faults. It does not establish delivery guarantees at an offset
commit boundary.

### Relay connection reuse

During a five-minute mixed run, ClickHouse stored 60 of 61 expected
errors. At the missing event's timestamp nginx reported HTTP 502 after
Relay reset the upstream connection. Both replacements had already
completed. The five-second send interval coincides with the
[pinned Relay header timeout](https://github.com/getsentry/relay/blob/0a84f5643df8b6e03f81bb3d7dca847c88a78a2e/relay-config/src/config.rs#L702-L716).
That timing suggests a race when nginx reuses an idle connection.

Compact startup derives `nginx-compact.conf` from the pinned upstream
configuration. It expires idle connections to Relay after three seconds.
The web pool and independent profile keep their original settings.
Check the `upstream relay` block with
`docker exec tinysentry-nginx-1 nginx -T` on a disposable guest.

To repeat the active failure check, start compact execution with
`TINYSENTRY_CHILD_RECOVERY=once` and record container IDs and the
initial count of distinct errors. Run `make compact-mixed`. Follow the
failure procedure above during ingestion, terminating `events-consumer`
after eight new errors and `snuba-errors-consumer` after eighteen.
Compare launch lines since startup, nginx envelope statuses and
`count(), uniqExact(event_id)` in ClickHouse `errors_local`.

On a populated 8 GiB guest, both counts rose from 122 to 183. All
183 envelope requests returned HTTP 200. The API checks passed for
61 errors in one issue, 61 trace IDs and 61 log messages. Only the two
targeted children relaunched. All 23 containers kept their IDs with
zero automatic restarts and no guest OOM kills. On compact shutdown
both supervisors exited with status 143. An earlier Django shutdown
failure accompanied by Kafka errors did not recur on the two later
stops of this guest. Its cause remains open. These were controlled
SIGTERM exits during low-volume traffic. They do not establish behavior
at a specific offset commit or rule out other causes of HTTP 502.

## Prepared guest reset

The [timing record](../reference/prepared-8g.json) covers a single,
private developer instance. A fresh logical restore into empty volumes
produced a different Sentry secret, Relay identity and project key from
the preceding installation. Restoring a memory checkpoint **reuses that
instance's identity**. Never share the disk, run two copies concurrently,
reuse it across tenants or publish a checkpoint. Treat all guest memory
as secret. Reset discards every write since preparation.

| Launch | QEMU startup (s) | Whole wake through verified SDK issue (s) |
|---|---:|---:|
| First load | 43.25 | 55.83 |
| Reset 1 | 9.48 | 19.31 |
| Reset 2 | 10.63 | 20.72 |
| Reset 3 | 25.27 | 37.05 |
| Reset 4 | 31.25 | 40.90 |
| Reset 5 | 13.12 | 21.02 |

Three of five subsequent resets finished under 30 seconds. Their
median across all five was 21.02 seconds. Each of the six launches
left exactly one stored error, with six distinct IDs across launches.
The guest had no swap, no kernel OOM kills and no automatic container
restarts. API checks included login, project DSN lookup, SDK submission,
event payload and issue membership. The ten unmodified upstream cases
passed separately after reset 5.

The host was busy. QEMU process disk reads sampled after verification
ranged from under 1 MiB to over 6 GiB. Cache residency was uncontrolled.
The observations support a fast cached path. They do not establish an
absolute latency guarantee or time to create a new identity.

### Reproduction boundary

1. Use a disposable x86_64 KVM guest with four vCPUs, 8 GiB, no swap
   and a writable qcow2 disk. Use QEMU 11.1.4, q35, host CPU, virtio
   disk and NIC, and a private monitor socket. Stage all tools and test
   dependencies before blocking outbound access. Keep SSH available.
2. With the verified images cached, time `make full-restore` using
   parallel startup. Stop the standard profile and stage the test
   environment. Enable one child replacement, start the compact
   profile and run `make compact-prime`. The measured times were 115,
   11, 37 and 29 seconds respectively. Verify empty error storage,
   service health and the absence of attached clients. Sync the disk.
3. From the monitor issue `stop`, `savevm prepared` and `info snapshots`.
   Confirm the checkpoint before exiting QEMU. The VM state was
   7.58 GiB. The interval to confirmed completion was about 98 minutes
   under heavy I/O contention. A separate migration-file attempt failed
   during disk handoff and was discarded.
4. Start the host monotonic timer just before launching a new QEMU
   process with the same arguments and `-loadvm prepared`. Include
   daemon startup, SSH availability, guest UTC clock correction from the
   host and `make compact-first` in the guest. Stop the host timer after
   the command returns successfully. The guest timer covers only the
   workload and validation. Never subtract it from the wake result.
5. Check `errors_local` for one distinct new event and inspect container
   restart counters. Exit the disposable VM and repeat step 4 to discard
   its copy-on-write changes. Rebuild from logical seeds when the pins,
   guest hardware, dependencies or instance owner change.

The earlier unprimed trial took 40.24 seconds including user creation.
Its guest clock lagged after resume, so all six later trials include
clock correction. Workload and host conditions differ between trials.
