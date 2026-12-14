# Configuration Reference

All options are passed to `require("pair").setup({})`. Defaults live in
[`lua/pair/config/default.lua`](../lua/pair/config/default.lua).

## Merge semantics

- **Maps are deep-merged** — `ui = { width = 0.5 }` keeps every other `ui` key.
- **Lists are replaced** — `filetypes = { "lua" }` means *only* Lua.
- **Invalid values are corrected, not fatal** — each correction emits one
  `vim.notify` warning at `setup()` time.
- **`setup()` is idempotent** — re-running it tears down the previous augroup,
  keymaps and panel before applying the new options.

## Core

| Option | Type | Default | Description |
|--------|------|---------|-------------|
| `enabled` | boolean | `true` | When `false`, `setup()` registers no autocmds, keymaps or windows. |
| `auto_trigger` | boolean | `true` | Analyse automatically on text changes. `:PairAnalyze` still works when `false`. |
| `delay_ms` | number | `300` | Debounce window. **Higher = less frequent analysis.** Corrected to the default if negative. |
| `minimum_trigger` | number | `3` | Reserved for future use. |
| `filetypes` | string[] | js, jsx, ts, tsx, python, go, rust, ruby, java, lua | Filetypes the agent attaches to. Replaced wholesale. |
| `log_level` | number | `3` (WARN) | `vim.log.levels` value for plugin messages. |

## `analysis`

| Option | Type | Default | Description |
|--------|------|---------|-------------|
| `depth` | string | `"file"` | `"buffer"` (lines only), `"file"` (+ path/size), `"project"` (+ root, LSP, workspace). Invalid values fall back to `"file"`. |
| `max_lines` | number | `2000` | Buffers larger than this are skipped entirely; smaller buffers are read up to this many lines and flagged `truncated`. |
| `enable_treesitter` | boolean | `true` | Attach parser info to the context when a parser exists. Absence is never an error. |
| `project_markers` | string[] | `package.json`, `pyproject.toml`, `Cargo.toml`, `go.mod`, `.git` | Searched upward with `vim.fs.find`. Returns `nil` when none match. |

## `suggestions`

| Option | Type | Default | Description |
|--------|------|---------|-------------|
| `max_count` | number | `5` | Maximum suggestions shown per analysis (applied after ranking). Must be `>= 1`. |
| `minimum_confidence` | number | `0.5` | Drop suggestions below this. Must be within `[0,1]`. |
| `disabled_rules` | string[] | `{}` | Rule ids to skip, e.g. `{ "R003" }`. |
| `priority` | table | see below | Lower number = ranked higher. |

```lua
priority = {
  critical = 1,
  security = 2,
  performance = 3,
  best_practices = 4,
  style = 5,
}
```

Ranking is: priority ascending, then confidence descending, then line ascending.

### Rule ids

| ID | Rule | Category | Confidence |
|----|------|----------|-----------|
| R001 | Debug statement left in source | best_practices | 0.90 |
| R002 | `TODO`/`FIXME`/`XXX` without an owner | best_practices | 0.65 |
| R003 | Function longer than 60 lines | style | 0.60 |
| R004 | Loose equality (`==` / `!=`) in JS/TS | best_practices | 0.70 |
| R005 | Dynamic code execution | security | 0.80 |

Note that `minimum_confidence` above `0.65` silently hides R002 and R003.

## `ui`

| Option | Type | Default | Description |
|--------|------|---------|-------------|
| `position` | string | `"right"` | `"left"` or `"right"`. |
| `width` | number | `0.4` | `<= 1` is a fraction of `columns` (clamped to `>= 0.1`); `> 1` is an absolute column count. Minimum 20 columns. |
| `height` | number | `15` | Lines. Must be `>= 3`; capped at `lines - 4`. |
| `border` | string | `"rounded"` | Any `nvim_open_win` border value. |
| `auto_open` | boolean | `true` | Open the panel when suggestions arrive. When `false`, the panel only opens via `:PairToggle`, but diagnostics still appear. |
| `winblend` | number | `0` | Pseudo-transparency (0-100). |

The panel never takes focus when it opens, and always renders into its own
scratch buffer.

## `keymaps`

```lua
keymaps = {
  panel = {   -- buffer-local to the suggestion panel
    accept = "<CR>",
    reject = "x",
    next = "j",
    prev = "k",
    close = "q",
  },
  global = {  -- <leader>-prefixed only
    toggle = "<leader>ap",
    explain = "<leader>ax",
    ignore = "<leader>ai",
  },
}
```

Set any entry to `false` to skip it. `<Esc>` always closes the panel.

Bare motions (`j`, `k`, `[`, `]`) are **never** mapped outside the panel buffer;
a regression test asserts this.

## `lsp`

| Option | Type | Default | Description |
|--------|------|---------|-------------|
| `enabled` | boolean | `true` | Register `LspAttach`/`LspDetach` hooks. |
| `publish_diagnostics` | boolean | `true` | Publish suggestions to pair's own `vim.diagnostic` namespace. |
| `suppress_overlapping` | boolean | `true` | Hide suggestions on lines the LSP already reported. |

## `telemetry`

| Option | Type | Default | Description |
|--------|------|---------|-------------|
| `enabled` | boolean | `false` | Even when `true`, events are buffered in memory only — the module contains no network transport. |

## Full example

```lua
require("pair").setup({
  delay_ms = 200,
  filetypes = { "lua", "python", "typescript" },

  analysis = {
    depth = "project",
    max_lines = 5000,
  },

  suggestions = {
    max_count = 3,
    minimum_confidence = 0.6,
    disabled_rules = { "R003" },
  },

  ui = {
    position = "left",
    width = 60,
    height = 20,
    border = "single",
    auto_open = false,
  },

  keymaps = {
    panel = { accept = "a", reject = "d" },
    global = { toggle = "<leader>pp", explain = false },
  },

  lsp = { suppress_overlapping = false },
})
```

Inspect the result with `:PairDebug` or `:checkhealth pair`.
