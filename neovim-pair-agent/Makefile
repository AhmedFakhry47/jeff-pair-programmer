.PHONY: test smoke lint format check all

NVIM ?= nvim
PLUGIN_DIR := $(shell pwd)

all: check

## Run the full Lua test suite inside a real Neovim.
test:
	@$(NVIM) --headless -l tests/run.lua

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

## Static analysis (skipped when luacheck is absent).
lint:
	@if command -v luacheck >/dev/null 2>&1; then \
		luacheck lua plugin tests; \
	else \
		echo "luacheck not installed - skipping (brew install luarocks && luarocks install luacheck)"; \
	fi

## Formatting check (skipped when stylua is absent).
format:
	@if command -v stylua >/dev/null 2>&1; then \
		stylua --check lua plugin tests; \
	else \
		echo "stylua not installed - skipping (brew install stylua)"; \
	fi

## Everything CI runs.
check: lint format test smoke
