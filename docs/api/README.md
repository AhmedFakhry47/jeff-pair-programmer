# API Documentation

> Previous versions of this page listed REST endpoints, a GraphQL schema,
> webhooks and "Version 1 / Version 2" base URLs. **None of that exists** — this
> repository ships a Neovim plugin, not a service. The fictional sections have
> been removed.

## Actual API surface

The only public API is the Lua API of **neovim-pair-agent**:

- **[Full API reference](../../neovim-pair-agent/docs/api.md)** — every function,
  all covered by `make test`

### Entry points

```lua
local pair = require("pair")

pair.setup(opts)        -- configure and start (idempotent)
pair.attach(bufnr)      -- attach to a buffer; false if unsupported
pair.detach(bufnr)      -- clean up a buffer
pair.analyze(bufnr)     -- analyse now, bypassing the debounce
pair.on_attach(c, buf)  -- helper for lspconfig's on_attach
pair.toggle()           -- toggle the suggestion panel
pair.stop()             -- remove all hooks
pair.debug_info()       -- state snapshot
```

### User commands

`:PairAnalyze`, `:PairToggle`, `:PairExplain`, `:PairPause`, `:PairResume`,
`:PairSkill {name}`, `:PairStop`, `:PairDebug`, and `:checkhealth pair`.

### Suggestion shape

The contract between the generator, the UI and the diagnostics layer:

```lua
{
  index = 1, rule = "R001", title = "...", category = "best_practices",
  severity = "warning", confidence = 0.9, lnum = 12, text = "...",
  reason = "...", code = nil,
}
```

### Skill contract

Each skill is a table exposing `execute(args) -> table`. `pair.skills.execute()`
never throws; unknown skills and failures return `{ ok = false, error = "..." }`.
See [`skills/`](../../neovim-pair-agent/skills/) for the `SKILL.md` of each.

## Not applicable

This project has no HTTP surface, no authentication, no versioned endpoints and
no network transport of any kind — including telemetry, which buffers events in
memory only. If a service is ever added, document it here and update
[PRD 002 §7](../prd/002-repository-remediation.md) first.
