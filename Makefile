.PHONY: setup setup-all test smoke lint format eval eval-update ranker sidecar-test check all

NVIM ?= nvim
PLUGIN_DIR := $(shell pwd)

all: check

## Check prerequisites, install dev tooling and verify the install.
## Safe by default; see scripts/setup.sh --help for the optional extras.
setup:
	@./scripts/setup.sh

## Everything: dev tooling, the local model, the Python sidecar and a
## lazy.nvim spec written into your Neovim config.
setup-all:
	@./scripts/setup.sh --all

## Run the full Lua test suite inside a real Neovim.
test:
	@$(NVIM) --headless -l tests/run.lua

## Measure suggestion quality against the labelled corpus, and fail on any
## regression versus the committed baseline.
eval:
	@$(NVIM) --headless -l eval/run.lua --baseline eval/baseline.json

## Re-record the baseline. Only run this when a change is a deliberate,
## reviewed improvement - never to make a red build go green.
eval-update:
	@$(NVIM) --headless -l eval/run.lua --json 2>/dev/null | python3 -m json.tool > eval/baseline.json
	@echo "baseline updated:"
	@$(NVIM) --headless -l eval/run.lua

## Load the plugin exactly as a user would and fail on any error output.
smoke:
	@echo "== smoke: require('pair').setup({}) =="
	@out=$$($(NVIM) --headless --clean --cmd "set rtp+=$(PLUGIN_DIR)" \
		-c "lua require('pair').setup({})" \
		-c "lua assert(require('pair.core.agent').is_running(), 'agent not running')" \
		-c "lua require('pair.health').check()" \
		-c "qa!" 2>&1); \
	status=$$?; \
	if [ -n "$$out" ] || [ $$status -ne 0 ]; then \
		echo "$$out"; echo "FAILED (exit $$status)"; exit 1; \
	fi
	@echo "ok: loads clean, agent running, checkhealth passes"

## Static analysis. Skipped locally when absent, but NEVER skipped in CI:
## five CI runs failed on lint while `make check` printed "skipping" locally,
## which is exactly how the breakage went unnoticed.
# luarocks installs into ~/.luarocks/bin, which is not on PATH by default.
# Without this, `make lint` silently skipped locally while CI - where the tool
# IS on PATH - failed. A local check that cannot fail is worse than no check.
export PATH := $(HOME)/.luarocks/bin:$(PATH)

lint:
	@if command -v luacheck >/dev/null 2>&1; then \
		luacheck lua plugin tests; \
	elif [ -n "$$CI" ]; then \
		echo "luacheck missing in CI - refusing to skip"; exit 1; \
	else \
		echo "luacheck not installed - skipping. Install (must be Lua 5.1/LuaJIT):"; \
		echo "  brew install luajit luarocks"; \
		echo "  luarocks --lua-dir=/opt/homebrew/opt/luajit --lua-version=5.1 install luacheck"; \
	fi

## Formatting check. Same CI rule as lint.
format:
	@if command -v stylua >/dev/null 2>&1; then \
		stylua --check lua plugin tests; \
	elif [ -n "$$CI" ]; then \
		echo "stylua missing in CI - refusing to skip"; exit 1; \
	else \
		echo "stylua not installed - skipping (brew install stylua)"; \
	fi

## Train the acceptance ranker from the local feedback log (ISS-018).
## Requires uv; the plugin itself never needs Python.
ranker:
	@cd tools && uv run pair-ranker train --output $${HOME}/.local/share/nvim/pair/ranker.json

## Tests for the Python sidecar.
sidecar-test:
	@if command -v uv >/dev/null 2>&1; then \
		cd tools && uv run python -c "import sys; sys.path.insert(0,'src'); from pair_tools.ranker import train; print('sidecar imports ok')"; \
	else \
		echo "uv not installed - skipping sidecar tests"; \
	fi

## Everything CI runs.
check: lint format test smoke eval
