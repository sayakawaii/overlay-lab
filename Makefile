.PHONY: help deps up down verify web bench build-server build-web clean

ROOT := $(abspath $(dir $(lastword $(MAKEFILE_LIST))))
export OVERLAY_LAB_ROOT := $(ROOT)

help: ## Show available targets
	@awk 'BEGIN {FS = ":.*##"; printf "overlay-lab targets:\n\n"} /^[a-zA-Z_-]+:.*?##/ { printf "  %-14s %s\n", $$1, $$2 }' $(MAKEFILE_LIST)

deps: ## Install Open vSwitch and lab tools (requires sudo)
	@bash $(ROOT)/lab/scripts/install-deps.sh

up: ## Bring up VXLAN overlay lab from lab/topology.yaml
	@bash $(ROOT)/lab/up.sh

down: ## Tear down lab cleanly
	@bash $(ROOT)/lab/down.sh

verify: ## Run connectivity / isolation / VXLAN capture checks
	@bash $(ROOT)/lab/verify.sh

build-server: ## Build Go observation server
	@cd $(ROOT)/server && go build -o overlay-lab-server ./cmd/server

build-web: ## Build React frontend
	@cd $(ROOT)/web && npm run build

web: build-server ## Start observation console (API + static UI)
	@bash $(ROOT)/lab/scripts/run-web.sh

bench: ## Run kernel vs DPDK software-PMD benchmarks
	@bash $(ROOT)/bench/run.sh

clean: down ## Remove build artifacts
	@rm -f $(ROOT)/server/overlay-lab-server
	@rm -rf $(ROOT)/web/dist
