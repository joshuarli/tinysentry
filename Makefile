.PHONY: test lint reference reference-check clean help

# The lint/test closure is the task graph in tasks/tasks.xsh, run by the pinned
# Buildlib task entry. These rules only delegate, so they take no
# prerequisites: Make never schedules a step the runner also schedules. A
# numeric -jN reaches the runner's own scheduler.
BUILDLIB_TASK = sh bootstrap/buildlib-tasks tasks/tasks.xsh run
BUILDLIB_TASK_JOBS = $(patsubst -j%, --jobs %,$(filter-out -j,$(filter -j%,$(MAKEFLAGS))))

help: ## Show this help
	@grep -E '^[a-z-]+: ## ' $(MAKEFILE_LIST) | sort | awk -F': ## ' '{printf "  make %-16s %s\n", $$1, $$2}'

test: ## Run the XSH test suite
	@$(BUILDLIB_TASK) $@$(BUILDLIB_TASK_JOBS)

lint: ## Type-check and lint the XSH sources
	@$(BUILDLIB_TASK) $@$(BUILDLIB_TASK_JOBS)

reference: ## Regenerate reference/inventory.json from the pinned sources
	@$(BUILDLIB_TASK) $@$(BUILDLIB_TASK_JOBS)

reference-check: ## Verify the committed reference inventory is current
	@$(BUILDLIB_TASK) reference-check$(BUILDLIB_TASK_JOBS)

clean: ## Remove .work/tmp scratch only
	@if test -L ./.work || { test -e ./.work && ! test -d ./.work; }; then \
	  printf '%s\n' 'make clean: ./.work must be a local directory' >&2; exit 1; \
	fi
	rm -rf -- ./.work/tmp
