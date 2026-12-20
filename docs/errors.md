# Errors-only qualification

Use a disposable x86_64 Linux VM with a dedicated Docker socket at
`/var/run/docker.sock`. The experiment binds nginx to `127.0.0.1:9000`.
Use synthetic data only. The upstream configuration assumes a trusted
single tenant and contains development defaults for internal services.
Keep the checkout private to the test user. Dispose of the VM and its
volumes together. Files under `.work/tmp` include instance keys.

## Prerequisites

The run used Ubuntu 24.04, Docker Engine 29.1.3, Compose 2.40.3, Buildx
0.30.1, 10 vCPUs, 24 GiB RAM and a 68 GiB virtual disk. Install Make,
curl, OpenSSL, GNU tar, sha256sum and mise 2026.12.8. Run from the
repository root as a user with access to the dedicated daemon. Use the same
user throughout so the bootstrap caches and instance files remain accessible.

Mise supplies development tools. Buildlib owns the tasks and XSH owns the
lifecycle. The SDK programs are test subjects. They only raise synthetic
errors and flush the unmodified SDKs.

```sh
mise run setup
mise run sdk-setup
make test lint reference-check
make envelopes
```

The optional last command uses Sentry CLI 0.49.0 on PATH and a local
receiver on port 38969. It clears inherited SDK configuration and checks
the decoded events. This check can run on a Mac without Docker.
The live tests use Python 3.12 with sentry-sdk 2.54.0 and Node 22.22.0
with @sentry/node 11.27.0. The fixture locks include hashes.

## Start TinySentry

```sh
make errors-init
make up
make status
make qualify
make stop
```

Initialization downloads the pinned self-hosted source archive, verifies
its SHA-256 and replaces the floating nodestore URL with a commit and
archive hash. The [Compose overlay](../oci/errors.json) pins the remote
images, gives the three local builds their own tags, uses project-scoped
volumes and selects Docker's rotating local logs. The web build precedes
cleanup. Python build dependencies and the cron image's apt packages still
depend on external indexes. The local builds are not bit-reproducible.

XSH generates the Sentry secret and Relay identity, sets up file ownership,
creates the SeaweedFS nodestore, bootstraps Snuba and runs Sentry migrations
and Kafka topic creation. It writes the initialization marker only after
those commands succeed. A second initialization refuses to reuse the
directory or existing volumes. After an interrupted initialization, inspect
`make status` and the affected service logs, then retry on a fresh guest.
There is no in-place upgrade or repair command.

`make up` uses Compose dependencies and health checks with pulls and builds
disabled. `make qualify` creates a disposable non-admin user, logs in on
loopback and reads the internal project's public DSN. It rejects a missing,
non-loopback or mismatched DSN. It submits a pair of Python exceptions with one explicit fingerprint, a Python control and a
Node exception. It polls event details by SDK ID, checks the messages,
grouping, issue project and release, then searches for the three issues by
project and release. The same query for an unused release must return none.
Keep this project and release dedicated to the fixtures.

The test stops the stack and checks all 28 candidate containers exited
with status 0 or 143. A forced stop fails the candidate test and leaves
the stack stopped for inspection. The upstream reference skips this exit
check because three services previously required SIGKILL. The test then
restarts the stack and rechecks the same IDs and searches. Each run creates
another user and four events. A successful run leaves the stack running. A service health check
alone does not establish event readiness.

## Compare upstream

Use the same guest specification and a clean checkout. Extract the pinned
self-hosted commit to `.work/tmp/self-hosted`. The API test shares port
9000 with the candidate. Stop one before starting the other.

```sh
mkdir -p .work/tmp/self-hosted
git -C "$SELF_HOSTED_CLONE" archive 30b769c563c717b31f47da2a4f8c11748bfff63c | tar -xf - -C .work/tmp/self-hosted
cd .work/tmp/self-hosted
printf 'COMPOSE_PROFILES=errors-only\nSENTRY_BIND=127.0.0.1:9000\n' > .env.custom
./install.sh --skip-user-creation --no-report-self-hosted-issues --skip-commit-check --no-apply-automatic-config-updates
cd ../../..
printf "\nsystem.url-prefix: http://127.0.0.1:9000\n" >> .work/tmp/self-hosted/sentry/config.yml
make reference-up
make reference-qualify
make reference-stop
```

For the full reference, change the profile in `.env.custom` to
`feature-complete` and rerun the installer before starting it.
The upstream installer can change Docker resources outside the checkout.
Never run this experiment on a shared daemon.

## Memory observations

With the stack running, run one of the following as root on the guest.
The sampler expects systemd Docker scopes and cgroup v2.

```sh
sh scripts/xsh/run scripts/reference/memory.xsh sentry-self-hosted
sh scripts/xsh/run scripts/reference/memory.xsh tinysentry
```

The sampler sums Pss in KiB from each container process's smaps_rollup
and memory.current in bytes from each container cgroup. PSS apportions
shared mappings. Cgroup memory includes charged cache and kernel memory.
Neither includes the host daemon or VM. Sampling is sequential. A process
can exit during a read, in which case discard the failed sample.
