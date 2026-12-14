# Neovim-Pair-Agent Documentation

A pair-programming side panel for Neovim: rule-based analysis of the buffer you
are editing, surfaced as a floating panel plus `vim.diagnostic` entries.

> **Status:** working baseline. Analysis is local and rule-based — there is no
> AI/LLM backend yet, and no network transport exists anywhere in the plugin.

## Contents

- [Getting Started](./getting-started.md) — install, verify, first run, troubleshooting
- [Configuration](./configuration.md) — every option, with merge semantics
- [API Reference](./api.md) — every public function (all test-covered)

## At a glance

| | |
|---|---|
| Neovim | 0.9+ (tested on 0.12) |
| Mandatory dependencies | none |
| Optional | nvim-treesitter, telescope.nvim, nvim-lspconfig (feature-detected) |
| Entry point | `require("pair").setup({})` |
| Health check | `:checkhealth pair` |
| Tests | `make test` (87 assertions, runs inside real Neovim) |

## Commands

| Command | Description |
|---------|-------------|
| `:PairAnalyze` | Analyse the current buffer now |
| `:PairToggle` | Toggle the suggestion panel |
| `:PairExplain` | Full detail for the selected suggestion |
| `:PairPause` / `:PairResume` | Pause / resume suggestions |
| `:PairSkill {name}` | Run `code-review`, `code-gen` or `linter` |
| `:PairStop` | Remove all hooks and tear down |
| `:PairDebug` | State snapshot for bug reports |

## Rules

| ID | Rule | Category |
|----|------|----------|
| R001 | Debug statement left in source | best_practices |
| R002 | `TODO`/`FIXME`/`XXX` without an owner | best_practices |
| R003 | Function longer than 60 lines | style |
| R004 | Loose equality in JS/TS | best_practices |
| R005 | Dynamic code execution | security |

## Module map

```
lua/pair/
  init.lua                        public API
  config/{default,init}.lua       defaults, merge + validation
  core/
    agent.lua                     autocmds, debouncers, accept/reject
    context_builder.lua           context capture
    rules.lua                     analysis rules (pure)
    recommendation_generator.lua  filter -> rank -> dedupe -> truncate -> format
    state_manager.lua             session + buffer state
    telemetry.lua                 opt-in, in-memory only
  ui/rendering_engine.lua         scratch-buffer float panel
  integrations/lsp.lua            LspAttach, diagnostic merging
  skills/                         code_review, code_gen, linter
  health.lua                      :checkhealth pair
plugin/pair.lua                   user commands
```

## Development

```bash
make test     # Lua suite inside a real Neovim
make smoke    # load as a user would; fails on any error output
make check    # lint + format + test + smoke
```

## Related

- [PRD 002: Repository Remediation](../../docs/prd/002-repository-remediation.md)
- [Plugin README](../README.md)
