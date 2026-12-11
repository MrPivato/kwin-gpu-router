# SPDX-License-Identifier: MIT
.DEFAULT_GOAL := help

.PHONY: help all probe test lint verify install uninstall clean

help: ## Show this help
	@awk 'BEGIN {FS = ":.*?## "} /^[a-zA-Z_-]+:.*?## / {printf "  %-12s %s\n", $$1, $$2}' $(MAKEFILE_LIST)

all: probe ## Build the probe

probe: ## Build probe/fpsprobe
	$(MAKE) -C probe

test: probe ## Run the GPU-selection tests
	bash tests/selection-test.sh

lint: ## Run shellcheck and markdownlint
	@command -v shellcheck >/dev/null 2>&1 || { echo "shellcheck not installed"; exit 1; }
	shellcheck scripts/*.sh tests/*.sh scripts/kwin-gpu-router
	@if command -v markdownlint-cli2 >/dev/null 2>&1; then \
		markdownlint-cli2 "**/*.md"; \
	else \
		npx --yes markdownlint-cli2 "**/*.md"; \
	fi

verify: probe ## Measure the current session's frame pacing
	./scripts/verify.sh

install: ## Install the user-level KWin GPU router
	./scripts/install.sh

uninstall: ## Remove the user-level KWin GPU router (asks for --yes)
	./scripts/uninstall.sh --yes

clean: ## Remove build artifacts
	$(MAKE) -C probe clean
