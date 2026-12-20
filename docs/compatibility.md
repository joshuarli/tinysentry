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
| Offline restore | Empty image store, verified archives, PostgreSQL dump, ClickHouse schema backup, new instance credentials | Private caches. Image import, logical restore and application startup have separate costs. |
| [Prepared reset](full.md#prepared-guest-reset) | Median 21.02 s through SDK issue verification across five resets of one prepared guest | Three below 30 s. First load took 55.83 s. No new identity on reset. |
| Development | Offline dependency resolution and editable modules in both application images | Full source checkouts, multi-service tests, workspace persistence and isolated reset remain open. |

## Behavioral matrix

“Exercised” denotes the specific observation in the last column. It does
not certify the wider feature. Recheck against each new upstream pin.

| Capability | Status | Evidence or required next proof |
|---|---|---|
| Errors, grouping, releases | Exercised | Python and Node SDK payloads, fingerprints, event-to-issue lookup and release search. |
| Mixed SDK workload | Exercised | Five minutes on an 8 GiB guest. Unique error, span trace and log message checks with [live workloads](full.md#live-workloads). |
| Consumer recovery | Partial | One replacement each for the Django and Snuba error consumers. A second exit stops the affected group. Recovery of pooled descendants and offset behavior under load remain open. |
| Restart and backlog | Exercised | 40 SDK errors during a taskworker pause, identity and issue checks across a controlled stop/start. |
| UI assets and caches | Exercised | Redirect, asset rewrite, Memcached and Valkey cases. Browser journeys remain open. |
| Transactions and profiling | Partial | Upstream transaction case queries profiles and spans. Verify individual profile contents and correlation. |
| Logs, metrics, feedback | Partial | Upstream ingestion and dataset queries. Existing rows can satisfy some upstream predicates. |
| Authentication | Partial | Local fixture login and authenticated API calls. Session expiry, logout and recovery remain open. |
| Authorization | Partial | Anonymous project key lookup returned HTTP 401 and the fixture login retrieved the DSN. Cross-project denial, role changes and token scopes remain open. |
| Replay | Open | Upload, segment retrieval, linkage and deletion. |
| Symbolication and source maps | Open | Upload known artifacts and verify resolved frames for native and JavaScript failures. |
| Alerts and task side effects | Open | Verify delivery in an isolated sink and check retries and duplicate suppression. |
| Uptime and cron monitors | Open | Target transitions, late check-ins, incident creation and recovery. |
| Retention | Partial | Cleanup jobs run. Verify expiry boundaries, deletion and preservation of recent data. |
| Backup and restore | Partial | Migration seeds restore. Recover populated databases, blobs, identities and offsets together. |
| Upgrades | Open | Migrate a populated prior release and exercise rollback or recovery. |

## Development checks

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

These are local experiments. Independent processes remain the fallback.
No upstream adoption is assumed.

## Publication

Apache-2.0 covers independently authored TinySentry tooling. The
[license inventory](../reference/licenses.json) tracks upstream terms,
including FSL-1.1-Apache-2.0 where applicable. Ten entries are verified,
twenty await review and one remains blocked by an unpinned input.
Keep runtime archives, database state, logs, credentials and memory
snapshots private. Before distribution, resolve each pin, collect
per-image transitive SBOMs, notices and source obligations, and review
modified components separately. Proprietary components remain excluded.

### Binary inventory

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
