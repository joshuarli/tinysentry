RUNTIME_TASKS = editable-test full-pack-upstream full-load-upstream prefork-up prefork-test compact-up compact-stop compact-test compact-guest compact-prime compact-first compact-mixed compact-parity snuba-prepare full-inline full-standard full-backlog full-guest full-pack full-load kafka-test worker-test full-init full-seed full-restore full-test errors-init up stop status qualify reference-up reference-stop reference-qualify envelopes
RUNTIME_TASKS += compact-population standard-population compare-population traffic recover-taskbroker sustain observe capture-traffic
RUNTIME_TASKS += live-destination live-probe live-check
.PHONY: dev-trace $(RUNTIME_TASKS) test lint reference reference-check clean help

# The lint/test closure is the task graph in tasks/tasks.xsh, run by the pinned
# Buildlib task entry. These rules only delegate, so they take no
# prerequisites: Make never schedules a step the runner also schedules. A
# numeric -jN reaches the runner's own scheduler.
BUILDLIB_TASK = sh bootstrap/buildlib-tasks tasks/tasks.xsh run
BUILDLIB_TASK_JOBS = $(patsubst -j%, --jobs %,$(filter-out -j,$(filter -j%,$(MAKEFLAGS))))

help: ## Show this help
	@printf 'Disposable Linux guest targets: %s\n' "$(RUNTIME_TASKS)"
	@grep -E '^[a-z-]+: ## ' $(MAKEFILE_LIST) | sort | awk -F': ## ' '{printf "  make %-16s %s\n", $$1, $$2}'

dev-trace: ## Run isolated trace computations with a pinned Sentry checkout
	@$(BUILDLIB_TASK) $@$(BUILDLIB_TASK_JOBS)

test: ## Run the XSH test suite
	@$(BUILDLIB_TASK) $@$(BUILDLIB_TASK_JOBS)

lint: ## Type-check and lint the XSH sources
	@$(BUILDLIB_TASK) $@$(BUILDLIB_TASK_JOBS)

reference: ## Regenerate reference/inventory.json from the pinned sources
	@$(BUILDLIB_TASK) $@$(BUILDLIB_TASK_JOBS)

reference-check: ## Verify the committed reference inventory is current
	@$(BUILDLIB_TASK) reference-check$(BUILDLIB_TASK_JOBS)

$(RUNTIME_TASKS):
	@$(BUILDLIB_TASK) $@$(BUILDLIB_TASK_JOBS)

clean: ## Remove .work/tmp scratch only
	@if test -e .work/tmp/tinysentry || test -e .work/tmp/self-hosted; then \
	  printf '%s\n' 'make clean: dispose of the dedicated guest with its instance and volumes together' >&2; exit 1; \
	fi
	@if test -L ./.work || { test -e ./.work && ! test -d ./.work; }; then \
	  printf '%s\n' 'make clean: ./.work must be a local directory' >&2; exit 1; \
	fi
	rm -rf -- ./.work/tmp
