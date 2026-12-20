# Synthetic traffic and application parity

Use separate disposable Linux VMs with fresh full installations and no
outbound network access. Keep all generated data private. The load target
is fixed to the internal project on the guest's loopback nginx listener.
Each guest needs rootful Docker, cgroup v2, a virtio disk named `vda`,
no swap and the integration environment from `mise run full-deps`.
Run one trial at a time in a checkout. The upstream test fixture sets a
known administrator password. Never point these tasks at a shared service.

## Choose a qualification tier

Use the cheapest tier that exercises the change, then run the relevant
live gates before accepting it. Times are goals. A passing cheaper tier
cannot waive a slower one.

| Tier | Budget | Command or boundary |
|---|---|---|
| T0 | <1 s | `sh scripts/xsh/run xsht test differential_test` checks normalization and rejects mismatches |
| T1 | <10 s | `./tinysentry dev-test` and `make dev-trace` exercise [editable sources](compatibility.md#development-checks) independently |
| T2 | <30 s | On a warm disposable guest, `TINYSENTRY_SECONDS=3 make traffic` exercises one mixed triple at 1/s |
| T3 | 1–5 min | Run both population suites and compare their snapshots |
| T4 | 5–60 min | Run `make sustain` with explicit rate and resource gates |
| T5 | Hours | Continuous soak remains unqualified. Separate five-minute trials include verification gaps. |

## Compare two implementations

Use the [full installation procedure](full.md) with identical software pins.
Run `make standard-population` on the standard guest and
`make compact-population` on the compact guest. Export
`TINYSENTRY_DISPOSABLE=1` in each guest first and keep the startup settings
for that guest, including any child recovery setting.

The cases exercise anonymous and authenticated access, logout, cron incident
creation and resolution, source mapping, exceptions with shared and unique
fingerprints, an attachment, nested spans, a structured log and three metric
types. Each side checks the API against the synthetic inputs. Copy only
`.work/tmp/standard-population.json` and `.work/tmp/compact-population.json`
into the same private checkout under `.work/tmp/` after both commands
succeed. Run `make compare-population`. The comparator matches cases and
messages, allowing group IDs to differ only when the mapping is one-to-one.
It detects both unexpected merging and unexpected splitting.

Regenerate both snapshots for schema 2. Alongside the four exceptions,
the comparator requires 12 matching observations covering login, logout,
cron failure and recovery, the original source frame, attachment, span
parent, log and counter, distribution and gauge results. Each suite
checks the original IDs before normalizing trial-specific values.
Kafka commit behavior, ClickHouse storage,
process isolation and failure recovery require their own infrastructure
tests. A development implementation can run the application cases against
a different topology without claiming those infrastructure guarantees.

## Capture once

The [v1 corpus](../reference/traffic-v1.json) comes from the pinned
Python and Node SDKs. To regenerate it in the source checkout, run
`mise run sdk-setup` and `make capture-traffic`. Both SDKs use local
capture transports. XSH selects the synthetic exception, application
frame, mechanism, SDK metadata, payload detail, transaction and span
operations and log fields. Review the diff before committing a new capture.
Never substitute production traffic.

The entries are normalized templates, so they omit host context, credentials,
absolute paths, thread data and original timing. Replay prepares every
envelope before the timer starts. It assigns a fresh trial namespace,
event IDs, fingerprints, trace and span IDs and synthetic timestamps.
Transactions use a one-second duration and one child span. The log for each
complete triple refers to that child. The error has its own grouping key.
No fixture application or SDK transport runs during the timed replay.
The Python API tests start after the storage check.

## Measure ingestion

After the population gate creates the local test account, run one rung.

```sh
export TINYSENTRY_DISPOSABLE=1
TINYSENTRY_RPS=1 TINYSENTRY_SECONDS=12 TINYSENTRY_SEED=0 make traffic
```

The generator schedules one item per envelope at absolute monotonic
deadlines with up to 16 concurrent requests. The default `mixed` scenario
cycles error, transaction and log, stopping at the requested count.
Use at least three envelopes. Set `TINYSENTRY_SCENARIO=errors` to isolate
the four exception shapes, short and larger payloads and shared and unique
groups. The seed controls their order. Keep the genuine SDK cases and the
[five-minute mixed workload](full.md#live-workloads) as separate checks.

The ladder accepts 1, 10, 20, 30, 50, 100, 500, 1000 and 5000 requests per second.
The default is 1 for 10 seconds. Each `make traffic` trial is bounded to 300 seconds and
5000 envelopes. These are input limits. The high rungs permit brief bursts
only. Stop escalating after a failure, schedule slip, growing backlog,
or resource pressure. Never extrapolate sustainable throughput from a burst.

- The JSON record with `target_rps` shows the requested rate and interval, actual count
  dispatched, HTTP 200 count, payload bytes, dispatch span, dispatch lag
  and HTTP latency. Quantiles use nearest rank. The nominal window includes
  one interval after the final scheduled dispatch. The sender rejects any
  lag over 100 ms or incomplete acceptance.
- The `schema: 2` result requires exact ClickHouse ID membership and row count
  twice for errors, transactions and logs. It uses event IDs for errors
  and transactions and the unique trace ID for each log. The API checks
  every exception, issue group, transaction's child and parent span IDs,
  and log body and trace ID. They do not count duplicate child spans.
  Each sender owns every sixteenth request. A separate worker reads
  ClickHouse at ten-second deadlines, so waiting for a query cannot
  occupy a sender or stall a later batch. The last sample starts after the
  final HTTP response. Each sample counts acknowledged IDs absent from
  the query result by family. Rows arriving during the query can lower
  that count. This measures pending storage work at sample points and
  misses peaks between them. The checks cannot detect duplicates that arrive after
  verification or prove crash durability.
- Rates in milli-RPS divide counts by the stated interval. Storage and
  verification times start at the first send. Verification includes
  API reads and polling. Four threads check individual errors and then
  distinct groups. Dataset queries check up to 25 traces at once.
  `item_lookups` counts individual error lookups and dataset batches.
  `lookup_us` measures those operations through success, including retries.
  Issue checks contribute only to total verification time. These figures
  cannot establish submission-to-visibility latency.
- Container CPU counters and guest disk sectors cover dispatch through
  storage polling, including background work. `service_cpu_us` breaks the
  CPU total down by container service. The two shared consumer entries
  each include all their children. The generator runs outside these
  cgroups. PSS is sampled after drain.
  Available RAM is sampled before replay, during periodic probes, after
  drain and after API verification. The generator shares the guest. Use isolated senders,
  repeated interleaved trials, equal budgets and sustained queue observations
  before attributing differences to a candidate.

## Qualify five minutes of mixed replay

Use a compact guest with four vCPUs, at most 8 GiB RAM and no swap.
After `make compact-population`, run these commands in order and stop
on failure. Leave scenario and seed unset.

```sh
export TINYSENTRY_DISPOSABLE=1
TINYSENTRY_RPS=10 TINYSENTRY_SECONDS=12 make traffic
make sustain
```

`make sustain` sends 3,000 envelopes at 10/s over
300 seconds with seed 0. It requires all 1,000 errors, 1,000 transactions
and 1,000 logs to survive storage and API verification. The verifier
performs 1,080 item lookups and checks 253 distinct issue groups.
Container identities and start times must remain stable through readback.
Restarts, OOM kills or less than 512 MiB sampled available RAM fail the run.
Each of 30 probes must start within one second of its ten-second boundary.
Each sample must have at most 100 acknowledged envelopes pending
across all families. Storage must be confirmed within ten seconds of the
last HTTP response, including polling time.

Use the exit status for qualification. The command prints measurements
even when a final threshold fails. Only a passing trial writes the private
observer handoff. These thresholds are experimental regression budgets.
A bounded five-minute run cannot determine maximum sustainable throughput.

For repeatability run `make sustain` three times in sequence on the same
installation without resetting state. Stop on any failed gate. Preserve
the JSON record with `"schema":2` from each trial separately. Every invocation uses a
fresh set of IDs and grouping keys.

### Capacity trial

After three passes, use `TINYSENTRY_RPS=20 make sustain`. Repeat at
30, 50 and 100/s only after qualifying each preceding rate. Only these
fixed five-minute rungs exceed the 5,000-item cap. The largest trial
produces 10,000 of each family, 2,503 issue groups and 10,800 item
lookups. Each rung permits ten seconds of pending traffic per sample. The final drain budget stays at
ten seconds. The API verifier has a separate 45-minute timeout.

The larger trial cancels dispatch on HTTP failure, a schedule miss over
100 ms, sampled memory below 512 MiB or clear evidence of excess backlog.
For that early stop it discounts up to 16 in-flight requests from the
scheduled count before subtracting stored rows. A completed
trial still checks the exact acknowledged IDs at every probe. Early
stops can leave data in flight and do not produce a passing report.
The sender shares the guest's CPU and memory budget. Keep this result
separate from any future experiment with an isolated generator.

The drain gate still includes the whole interval after the final HTTP
response. `before_first_poll_ms` measures time until the first poll
begins, `storage_polls` counts post-dispatch queries up to confirmation
and `storage_poll_ms` sums their wall time including Docker execution.
Writes can complete during a poll. Subtracting poll time would understate
ingestion latency.

The guest requires Linux PSI. `guest_io_some_us` counts wall time with
at least one task stalled on I/O from the initial through the post-drain
sample. This includes unrelated guest activity. `pending_before_confirmation`
shows what was missing at the last incomplete storage poll by family,
or zero counts when the first poll was complete.

Before dispatch the harness checks Kafka assignments for the taskworker,
ingest occurrences, event and transaction ingestion, Snuba errors,
transactions and EAP. A missing owner on any pinned partition blocks the
run even at zero lag. Sustained and recovery trials repeat the check after verification.
Both require each of `ingest-events`, `events`, `ingest-transactions`
and `transactions` to advance by exactly one record per expected event
of that family. Run with no other producers. Competing writes or offset
resets invalidate this isolated test. These counts complement the ID
checks because a ReplacingMergeTree merge can conceal an earlier duplicate.
Normal traffic also requires numeric taskworker commit and lag readings.
Use `docker exec tinysentry-kafka-1 kafka-consumer-groups --bootstrap-server
localhost:9092 --describe --all-groups` inside the guest to diagnose.
These endpoint samples cannot detect every transient reassignment.

## Recover Taskbroker under load

Use only a dedicated, disposable compact guest with the population suite
already passing. Run `TINYSENTRY_DISPOSABLE=1 make recover-taskbroker`.
Keep the seed, rate, scenario and duration unset. This command temporarily
freezes the running Taskbroker container, disrupting all task delivery.
If the harness itself is killed, check `docker ps --filter status=paused`
and run `docker unpause tinysentry-taskbroker-1` in that guest if necessary.

Replay schedules 120 envelopes at one per second. Ten seconds into the
run, a separate lane pauses Taskbroker for 67 seconds plus the assignment
query, exceeding the pinned 60-second Kafka session timeout. The query must find the taskworker partition unassigned, with
positive lag, while the other checked partitions retain owners. The
harness resumes the original container on normal and error returns.
The run needs successful requests before the pause, entirely inside it,
and after confirmed resume. Requests straddling a boundary still need
full reconciliation but do not count towards those three checks.
After full storage and API reconciliation the partition must have an
owner and its committed offset must reach at least the log end sampled
while frozen. New tasks can arrive after that sample. Container IDs and
start times must survive. The recovery JSON record reports both offset samples, topic counts
and the observed overlap. This recovery exercise does not qualify steady-state throughput
or exactly-once execution of background jobs.

### Taskbroker replay receipts

[Taskbroker](https://github.com/getsentry/taskbroker/blob/258a4deba7b7e45b0f184984068743ce57b5ebd3/src/grpc/server.rs#L297)
can delete a finished activation before Kafka commits its offset. A
reassigned consumer can then insert the same activation again. Compact
installs [two SQLite triggers](../patches/taskbroker/receipts.sql) after
the pinned store has migrated. They persist across restarts. The first
installation only covers retirements after the installation commits.

- Deleting a row in `Processing` or `Complete` records its activation ID,
  task name, partition and offset in the same transaction. Rollback
  preserves the activation and discards the receipt.
- An exact match on reinsertion increments the receipt's replay count
  and skips just that input row. Other rows in the batch still run.
  Pending and in-flight rows retain the upstream primary-key check.
- Taskbroker [publishes a retry with a new ID](https://github.com/getsentry/taskbroker/blob/258a4deba7b7e45b0f184984068743ce57b5ebd3/src/upkeep.rs#L542).
  A new ID or offset remains eligible. In-place processing deadline
  retries do not pass through the insert trigger.

The last 65,536 retirements share one window in the guest's Taskbroker
volume. The store uses globally unique activation IDs and does not
persist topic names. Do not transplant receipts across installations.
Receipts contain no task bodies. The table and its unique index add
SQLite writes. Each retirement beyond the window evicts the oldest row.
Switching to the standard profile removes the overlay and its history.

The receipt records removal, not successful external side effects.
A crash after a side effect but before retirement can still repeat it.
So can replay beyond the retention window or a new activation for the
same application event. The guarantee ends at the SQLite transaction.

The recovery gate also checks distinct receipt IDs for all 40 error and
40 transaction saves in the trial offset range. It reports skipped save
replays, then runs the pinned `examples.retry_state` task in the worker.
The first attempt requests a retry. The second must publish the terminal
Redis marker. The gate requires two distinct retirements and checks for
service changes and OOMs again. Use a dedicated guest with no concurrent
examples. An existing marker invalidates the probe.

#### Receipt qualification

A disconnected four-vCPU, 8 GiB guest with no swap ran the pinned
compact services with default Kafka commit intervals, queued saves and
`TINYSENTRY_CHILD_RECOVERY=once`. All five population tests passed.
Repeat `TINYSENTRY_DISPOSABLE=1 make recover-taskbroker` twice, stop and
restart compact on the same volumes, then run it again. No Kafka offsets
were reset. All 1,345 receipts present at shutdown retained their IDs,
positions and replay counts on restart.

| Trial | Pause to resume (ms) | Unassigned commit / end | Final commit / end | Blocked error / transaction saves | Retry offsets |
|---|---:|---:|---:|---:|---:|
| First | 69,099 | 387 / 539 | 831 / 831 | 2 / 1 | 863, 864 |
| Repeat | 68,911 | 892 / 1052 | 1358 / 1359 | 1 / 0 | 1367, 1368 |
| After restart | 69,511 | 1476 / 1634 | 1938 / 1938 | 2 / 2 | 1952, 1961 |

Each trial acknowledged 11 requests before, 69 during and 40 after
the interruption. Each reconciled all 120 records, 13 issue groups
and 40 records on each of the four event topics. Peak sampled backlog
was 48 each time. The second trial's remaining task arrived after
the outage sample. No container restarted or guest OOM occurred during
any trial.

For an independent check, read the matching `TaskActivation` messages
at the receipt offsets from partition zero of `taskworker` with automatic
commits and offset storage disabled. Activation IDs matched for the five
blocked error saves (387, 390, 900, 1476, 1480), three blocked transaction
saves (388, 1478, 1483) and all six retry records. Each retry pair had
attempts 0 and 1. Keep raw IDs and payloads private.

The same guest passed the 12-second smoke and one five-minute run at
10 mixed envelopes/s with receipts active. All 3,000 records reconciled
through storage and 1,080 API lookups, with 253 issue groups and exactly
1,000 records per checked Kafka topic. The 30 samples peaked at 40
pending and storage drained in 7.225 seconds. Post-drain PSS was 5.89 GiB
and minimum sampled available memory was 1.50 GiB. No new replays, OOM
kills or automatic restarts were observed during the workload. The host
was busy. This is one regression pass, insufficient to establish capacity
or the cost of the triggers.

After a clean stop, `make full-standard` removed both triggers and
the 10,136-row receipt table. The table recorded 24 suppressed deliveries
across all task types, including the eight saves above. SQLite integrity
passed with all seven migrations intact. The queue was empty at this
switch. The [rollback test](../tests/receipts_test.xsh) also exercises
removal with live rows. The full standard stack was not started here.

### Recovery results

The following results predate receipts. To reproduce these controls and
the inline experiment, use revision `ef76a2b`.

A 52-second pause left the worker assigned. The test rejected that run
and resumed the broker. At 67 seconds with the default 5,000 ms commit
interval, all 120 requests succeeded and the final API checks passed.
A periodic storage poll caught duplicates that disappeared after merges.
Matching the 40 synthetic IDs per family to distinct Kafka offsets found
40 records each in `ingest-events` and `ingest-transactions`, but **41**
each in `events` and `transactions`. ClickHouse's asynchronous insert
log also counted 41 rows per family. Duplication was visible before
storage, so final API readback alone would have missed it.

In the [same guest](../reference/taskbroker-8g.json), a global 250 ms
commit interval passed once. Setting it only on taskworker passed once
and **failed after a clean restart**. The latter trial recovered from
150 pending tasks to zero. Its 120 API checks passed, yet 40 incoming
transactions generated 41 downstream records. The same ID appeared at
offsets 1147 and 1158, 5.265 seconds apart. The shorter interval adds
commit work without reliably preventing duplicates. Keep the pinned default.

[Taskbroker stages offsets](https://github.com/getsentry/taskbroker/blob/258a4deba7b7e45b0f184984068743ce57b5ebd3/src/kafka/consumer.rs#L742)
for periodic commits. Its [SQLite store](https://github.com/getsentry/taskbroker/blob/258a4deba7b7e45b0f184984068743ce57b5ebd3/src/store/adapters/sqlite.rs#L485)
retains work on revocation and [completed tasks are deleted](https://github.com/getsentry/taskbroker/blob/258a4deba7b7e45b0f184984068743ce57b5ebd3/src/grpc/server.rs#L297).
Redelivery of completed work across reassignment is one possible cause.
The record counts alone cannot identify which activation ran twice.

Reproduce on a disconnected four-vCPU, 8 GiB guest without swap using
`TINYSENTRY_CHILD_RECOVERY=once` at startup. The control uses stock compact
settings. To repeat an interval probe, set only one of
`TASKBROKER_KAFKA_AUTO_COMMIT_INTERVAL_MS` or
`TASKBROKER_KAFKA_TOPICS__TASKWORKER__AUTO_COMMIT_INTERVAL_MS` to 250 on
Taskbroker before startup. For both recovery and sustained runs, the
`start_offsets` JSON gives partition zero's first offset per topic.
Use `records` for the count after verification. To diagnose a mismatch,
read just that range with `kafka-console-consumer` inside Kafka using
`--partition 0 --offset START --max-messages COUNT --timeout-ms 5000
--property print.offset=true --property print.timestamp=true`.
Match the synthetic event IDs from the guest's readback to distinct
offsets locally. Keep payloads and IDs out of published results.

### Save simple events in the ingest consumer

The pinned Sentry simple-event consumer normally enqueues a second
save step. The [two-line experiment](../patches/sentry/inline-save.patch)
passes the existing inline flags to `process_event`. Transactions and
simple errors that reach the direct save path then use the real Sentry
save functions in the ingest consumer. Other work still needs Taskbroker.
This moves work ahead of the ingest offset commit and changes the failure
and retry boundary. Keep the original consumer as the default.

To reproduce, use a **disposable checkout and guest**. Run the stock
compact population suite and save its snapshot privately. Extract the
module before stopping the stock instance. From the repository root run

```sh
set -e
file=.work/tmp/tinysentry/simple_event.py
docker cp tinysentry-events-consumer-1:/usr/src/sentry/src/sentry/ingest/consumer/simple_event.py "$file"
echo "f54714b38e0e2310593b1b6c0aa8737ebdc0afa95b7d4e386cebfda3438a5339  $file" | sha256sum -c -
patch -f -F 0 -i patches/sentry/inline-save.patch "$file"
chmod 644 "$file"
echo "98af041d6666d4e46a967efd942362d5f7b7a955c35a45c09200ecebdca3e430  $file" | sha256sum -c -
make compact-stop
```

In that checkout only, add this volume under the existing
`events-consumer` in `oci/compact.yaml`. The same Compose inputs must
be active during startup and pytest or the fixture can recreate the
consumer without the patch.

```yaml
    volumes:
      - ./simple_event.py:/usr/src/sentry/src/sentry/ingest/consumer/simple_event.py:ro
```

Run `make compact-up`, `make compact-population` and
`make recover-taskbroker` with the same environment as the control.
Check the mounted digest again after the tests. Use
`differential.compare` on the saved and current population snapshots.
Remove the mount while stopped to restore normal compact behavior.

#### Inline results

An initial live consumer replacement under I/O pressure coincided with two
guest OOM kills before replay. Kafka restarted and the Snuba group exited.
The stricter shutdown rejected the incident. Kafka and taskworker exited
137 and Snuba exited 1. Recreating Kafka on the retained volumes and
starting the stack preserved all 2,188 error IDs and issue assignments.
The OOM counter stayed at two through both subsequent fault trials.

In the recovered 8 GiB guest, both stock and patched population suites
passed five tests. Four payloads with group assignments and 12 other
application observations matched. The first comparison was discarded
because pytest replaced the container. The repeat used the overlay
throughout and verified the patched digest again after the suite.

| 120 mixed requests at 1/s | First pause | Second pause |
|---|---:|---:|
| Confirmed pause to resume (ms) | 68,155 | 68,520 |
| Requests before / during / after | 11 / 68 / 41 | 11 / 68 / 41 |
| Taskworker lag while unassigned / final | 154 / 0 | 176 / 8 |
| Ingest errors / downstream inserts | 40 / 40 | 40 / 44 |
| Ingest transactions / downstream inserts | 40 / 40 | 40 / 40 |
| Storage and API identities matched | 120 | 120 |
| Gate | Pass | Fail |

During the first pause, two ClickHouse samples saw unique errors
increase from 9 to 16 and transactions from 10 to 19. Peak sampled
pending work was eight. The second run still produced duplicate
inserts despite a final commit past the sampled outage. All three
repeated IDs belonged to Node `shared-1`. Their `save_event_start`
and `nodestore_insert` fields differed across inserts.

The [symbolication path](https://github.com/getsentry/sentry/blob/af516a4c77469b3661ccc3f08a8d2756dcad9882/src/sentry/tasks/store.py#L244)
can still dispatch work asynchronously. Inspect the half-open taskworker
range from the initial log end through the final log end. In the pinned
worker image, assign a read-only Kafka consumer to partition zero with
automatic commits and offset storage disabled. Decode each value as
`sentry_protos.taskbroker.v1.taskbroker_pb2.TaskActivation`, decompress
`parameters_bytes` with Zstandard and match synthetic IDs from readback.
In offsets [19810, 20230), ten IDs matched 10 JS symbolication, 12 process
and 13 save activations, all with distinct activation IDs.

| Downstream insert offsets | Symbolicate | Process | Save |
|---|---|---|---|
| 2246, 2266, 2269 | 19810 | 19811 | 19813, 20010 |
| 2268, 2272 | 19849 | 20004, 20043 | 20008, 20060 |
| 2270, 2276 | 19879 | 20003, 20042 | 20009, 20057 |

The first uncommitted offset at reassignment was **19811**. Its save
at 19813 was already in Kafka. Replaying that process task could create
a second save, and replaying the original save could produce a third
insert. Proving that sequence requires execution receipts per activation.
Do not promote the patch or raise the load based on the first pass.

## Live candidate probe

Use two independently initialized, isolated installations. Export
`TINYSENTRY_DISPOSABLE=1` in each. Keep all descriptors private. Establish
a temporary tunnel from the candidate web container's private Docker
gateway on port 19000 to the observer's loopback nginx port 9000. Bind
only to that bridge in the disposable VM. Keep public ingress closed and
do not connect the observer back to the candidate.

1. Run `make live-destination` on the observer. Transfer
   `.work/tmp/live-destination.json` privately to the same candidate path.
2. On the compact candidate run
   `TINYSENTRY_REVISION=$(git rev-parse HEAD) make live-probe` from the
   clean source checkout. A staged guest without Git needs the full
   source revision supplied by the caller.
3. Transfer `.work/tmp/live-result.json` back to the observer at the same
   path. Run `make live-check`. Close the tunnel and discard both private
   handoffs after verification.

The one-shot Django process in the running web image uses an explicit
observer DSN. It exports at most one error, span batch and profile chunk.
No test application runs during envelope replay. The observer checks the
error's trace ID, trial, revision, compact overlay digest, profile name
and scenario, both database spans with positive durations and a nonempty
profile by profiler and chunk IDs. The profile includes a synthetic 200 ms
sampling window. This measures real ORM and PostgreSQL operations in the
probe only. It leaves long-running workers and their DSNs unchanged.
Same-instance routing was rejected. The separate standard observer
verified the compact probe twice. Keep this outside timed replay until
paired instrumentation overhead is measured.

## Observe a completed trial

Copy the candidate's private `.work/tmp/traffic.json` to
`.work/tmp/observe.json` in a separately initialized observer that passed
its population gate. Run `TINYSENTRY_DISPOSABLE=1 make observe` there.
Use the same revision on both sides. Regenerate older reports. The
handoff includes a digest of the candidate Relay identity, duration,
offered, accepted, stored and queryable counts, drain and verification
times, minimum sampled available RAM and HTTP and lookup p99.
The observer checks for a different identity and sends
one synthetic event locally. It verifies the values by event ID without
exporting a second report. There is no automatic forwarding or retry loop.
The handoff happens outside the timed interval. Keep independent measurements
even when the observer is unavailable.

## Five-minute result

[One compact trial](../reference/sustain-8g.json) passed the gate above
after the 120-item smoke run. Two independent offline restores ran on a
busy x86_64 KVM host. Both guests had four vCPUs, 8 GiB, no swap,
outbound networking blocked and `TINYSENTRY_CHILD_RECOVERY=once`.
Both passed the five population cases. The second guest stayed idle
during replay, then retrieved and verified the summary. The first
guest rejected its own report.

| Measurement | Compact |
|---|---:|
| Offered, accepted, stored and API verified | 3,000 each |
| Distinct issues verified | 253 |
| Largest pending count across 30 observations | 34 |
| Pending on first poll after dispatch | 19 |
| HTTP p99 | 4.06 ms |
| Item lookup p99, including batches | 669.64 ms |
| Storage confirmation after last response | 7.80 s |
| First send through storage confirmation | 307.70 s |
| First send through final verification | 420.53 s |
| Container PSS after drain | 5.95 GiB |
| Minimum sampled available RAM | 1.45 GiB |
| Container restarts and guest OOM kills | 0 |

Storage checks found no missing or duplicate trial IDs. The busiest
sample at 270 seconds had 17 errors, 13 transactions and four logs pending.
The last sample had eight errors, nine transactions and two logs pending.
The 10/s offered rate becomes 9.75 items/s through storage confirmation
and 7.13 items/s through verification. The extra 112.84 seconds after
storage include all API and final consistency checks. Keep that cost
visible when optimizing the development loop. The busy host and single
trial preclude a performance comparison. Earlier trials below used
sequential per-item reads and had no periodic storage probes.

## Repeatability and failure analysis

[Four fully reconciled trials](../reference/sustain-repeats-8g.json)
each verified 3,000 IDs, 253 groups and 1,080 lookups on a busy host.
The runtime revision identifies the corresponding settings. Replay used
the 16-lane sender and independent sampler before the Kafka preflight.
Reproduce with the four-vCPU, 8 GiB compact installation, child recovery
set to `once` and the five-minute command above. Keep state between the
first two runs. Reconfigure and restart before testing changed settings.

| Compact settings | Peak pending | Drain (s) | Through verification (s) | Gate |
|---|---:|---:|---:|---|
| Server memory ratio 0.6 | 34 | 5.684 | 414.217 | Pass |
| Same, second trial | 313 | 6.709 | 386.493 | Backlog |
| Offline task setting, ratio 0.75 | 98 | 11.130 | 401.699 | Drain |
| Also use 64 KiB compression blocks | 36 | 11.227 | 413.728 | Drain |

The spike coincided with an offline model metadata task waiting on DNS
for roughly 52 seconds. The compact airgap setting skips that fetch.
The higher ratio alone still saw 15 failed ClickHouse asynchronous
inserts. After reducing compression buffers the next reconciled trial
recorded 1,288 successful asynchronous inserts with no observed failures.
The latter trial spent 94.6 CPU seconds in SeaweedFS, 82.0 in ClickHouse
and 77.4 in taskworker through storage confirmation. CPU totals alone
cannot explain the critical path. The host was shared throughout.

Two additional 3,000-envelope attempts were invalid at dispatch despite
HTTP acceptance. Maximum schedule lag was 305 and 952 ms. A Kafka
offset commit failure also stopped the Snuba group. During a subsequent
120-envelope smoke trial dispatch slipped 3.23 seconds. Kafka reported
a controller timeout, 13 Snuba children were replaced and a source-map
event timed out. All 23 containers were running. The taskworker partition
had no owner and lag reached 307. A manual Taskbroker restart restored
assignment and reduced lag to zero. The new preflight then blocked
dispatch on the still-unassigned ingest-occurrences partition.
Child replacement alone cannot establish processing health. Requalify
under stable host conditions before moving to 20/s.

After manually restarting both consumer groups, compact passed all five
population cases in 50.36 seconds. The next run failed during an HTTP
dataset read with a corresponding nginx 499. A repeat passed in 70.75
seconds with unchanged timeouts. Both successes matched the independent
standard snapshot on all four payloads, their grouping and 12 facts.
These results show manual recovery. No automatic broker repair was tested.

Two post-recovery T2 runs verified three of three items in 19.029 and
19.010 seconds from first send. The former waited 10.953 seconds for
storage confirmation despite finding all rows on the first poll. After
adding poll timings, the latter took 5.571 seconds for confirmation across
six polls totaling 570 ms of query wall time. Only the transaction
remained pending at the last incomplete poll. This small trial cannot
identify the bottleneck in the earlier five-minute runs.

Before shutdown validation, `TINYSENTRY_CHILD_RECOVERY=once ./tinysentry stop --profile compact`
returned success and left zero running containers. Inspect
`docker ps -a --filter exited=137` before disposing of the guest.
Fourteen services exited 0, seven exited 143 and both taskworker and
launchpad-taskworker exited 137. Docker reported OOMKilled false for
both and the guest OOM kill counter stayed at zero. This fails graceful
shutdown qualification. Check outstanding work and termination timing
under I/O pressure before accepting a shutdown change.

### Offline worker and shutdown checks

Two further seed-zero, 10/s trials on a busy host failed the five-minute
gate. Before the beacon change, all 3,000 records reconciled in storage
and through the API, with exactly 1,000 records on each checked Kafka
topic. Drain took 5.563 seconds, but the 190-second sample had 135 pending
against the limit of 100. The hourly beacon hit a DNS deadline on the
sole taskworker at that spike. Compact now disables that scheduled external
request along with model metadata fetching. The worker test exercises
both paths. It does not disable internal SDK reporting.

The stricter stop command saw 16 services exit 0 and seven exit 143.
All 1,147 error IDs and issue assignments matched after restart. The
compact parity test passed. The subsequent run accepted 3,000 requests
but a storage query timed out after 15 seconds during heavy guest I/O
pressure. A separate readback reconstructed expected IDs from the
synthetic fingerprint in the first ingest record. All 3,000 storage
IDs and application results matched across 1,080 API lookups. The
original timeout stands. Neither trial qualifies throughput or isolates
the beacon's effect on latency.

## First replay observations

Both guests ran concurrently on a busy x86_64 KVM host with four
vCPUs each, no swap and outbound access blocked. Standard used 20 GiB
and compact used 8 GiB with one child replacement permitted. Both started
from independent offline restores. The guest budgets differ. These short
observations cannot establish a speed ratio or maximum sustainable RPS.

The [mixed trial records](../reference/replay.json) cover two runs per
profile at 10 envelopes/s for 30 seconds with seed 0. Each sent 198,491
payload bytes across 100 errors, 100 transactions with one child span
each and 100 logs. Each guest stored and returned all 300 items on both
runs, with 28 distinct issue groups. No duplicate error or transaction
IDs or repeated log trace IDs appeared in the two storage checks.
The replay guests did not contain the SDK capture programs.

| Profile | Trial | HTTP p99 (ms) | Missing at first poll | Storage confirmed (s) | Lookup p99 (ms) | Verification complete (s) |
|---|---:|---:|---:|---:|---:|---:|
| Compact | 1 | 3.03 | 70 | 38.87 | 103.4 | 64.60 |
| Compact | 2 | 4.50 | 29 | 36.52 | 472.7 | 81.77 |
| Standard | 1 | 3.85 | 23 | 35.49 | 110.1 | 62.51 |
| Standard | 2 | 3.68 | 26 | 36.75 | 555.0 | 82.28 |

Times start at the first send. The first poll follows the final response.
Sequential readback made up a substantial share of the loop and varied
between trials. Storage confirmation includes the polling interval.
Missing rows at that first poll are a snapshot of pending work. They
do not establish a sustained queue growth rate.

Before those runs each guest completed error-only trials at 1 and 10
envelopes/s for ten seconds, then 100/s for five seconds. Both returned
all 500 errors in the burst. Compact still had 399 pending on first poll
and confirmed storage at 37.87 seconds. Standard had 405 pending and
confirmed storage at 16.54 seconds. Escalation stopped there. Each guest
then passed a mixed smoke run at 1/s for twelve seconds. A separate
observer retrieved the compact summary. An attempt to observe a local
report on its originating installation was rejected.

The original summary check covers a single post-run event. The internal SDK
still logged 403 responses during the application tests. The web
container logged Django CSRF rejections for `/api/1/envelope/` while
the nginx listener returned 200 for replay. The internal project DSN
falls back to the installation URL, which uses loopback. Inside the
web container that address reaches Django directly. Keep CSRF checks
intact. Live internal reporting needs a separate routable observer,
explicit SDK configuration, filtering and a bounded export budget.
The offline handoff makes no change to internal SDK configuration.
