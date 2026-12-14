# neovim-pair-agent

A pair-programming side panel for Neovim. It watches the buffer you are editing,
runs a set of analysis rules after you stop typing, and shows ranked suggestions
in a dedicated floating panel plus `vim.diagnostic` entries.

> **Status:** working baseline. Analysis is local and rule-based — there is
> **no AI/LLM backend** and no network code anywhere in this plugin.

```
make test     # 116 assertions, inside a real Neovim
make smoke    # loads as a user would; fails on ANY error output
make eval     # suggestion quality vs a labelled corpus; fails on regression
make check    # lint + format + test + smoke + eval
```

## Requirements

- Neovim **0.9+** (tested on 0.12)
- No mandatory dependencies.
- Optional, feature-detected: `nvim-treesitter`, `telescope.nvim`, `nvim-lspconfig`.

## Installation

### lazy.nvim

```lua
{
  "AhmedFakhry47/jeff-pair-programmer",
  event = "VeryLazy",
  opts = {},               -- same as calling require("pair").setup({})
}
```

### packer.nvim

```lua
use({
  "AhmedFakhry47/jeff-pair-programmer",
  config = function()
    require("pair").setup({})
  end,
})
```

### Local checkout

```lua
vim.opt.runtimepath:append("/path/to/jeff-pair-programmer")
require("pair").setup({})
```

Verify the install with `:checkhealth pair`.

## Usage

1. Open a file in a supported filetype (`:checkhealth pair` lists them).
2. Type. Analysis runs `delay_ms` after you stop (300ms by default).
3. Suggestions appear in the panel on the right and as diagnostics in the gutter.
4. `<leader>ap` focuses/toggles the panel; inside the panel use `j`/`k` to move,
   `<CR>` to apply or jump, `x` to dismiss, `q` to close.

Suggestions marked `*` carry a fix and `<CR>` **applies it** as a single
undoable edit. Unmarked suggestions have no safe mechanical fix, so `<CR>`
jumps to the line instead - the panel footer says which.

### Commands

| Command | Description |
|---------|-------------|
| `:PairAnalyze` | Analyse the current buffer immediately |
| `:PairToggle` | Toggle the suggestion panel |
| `:PairExplain` | Print full detail for the selected suggestion |
| `:PairPause` / `:PairResume` | Pause / resume suggestions for the session |
| `:PairSkill {name}` | Run a skill (`code-review`, `code-gen`, `linter`) |
| `:PairStop` | Remove all hooks and tear the agent down |
| `:PairDebug` | Dump plugin state for bug reports |

### Keymaps

Global keymaps are `<leader>`-prefixed only. **Bare motions like `j`, `k`, `[`
and `]` are never remapped globally** — navigation keys are buffer-local to the
suggestion panel.

| Scope | Key | Action |
|-------|-----|--------|
| global | `<leader>ap` | Toggle panel |
| global | `<leader>ax` | Explain selected suggestion |
| global | `<leader>ai` | Pause suggestions |
| panel | `j` / `k` | Next / previous suggestion |
| panel | `<CR>` | Apply the fix (`*` rows), or jump to the line |
| panel | `x` | Dismiss |
| panel | `q` / `<Esc>` | Close panel |

## Analysis rules

| ID | Rule | Category | Languages |
|----|------|----------|-----------|
| R001 | Debug statement left in source (`console.log`, `print`, `debugger`, ...) | best_practices | js, ts, python, lua, go, ruby |
| R002 | `TODO`/`FIXME`/`XXX` without an owner | best_practices | all |
| R003 | Function longer than 60 lines | style | lua, js, ts, python, go, ruby |
| R004 | Loose equality (`==` / `!=`) | best_practices | js, ts |
| R005 | Dynamic code execution (`eval`, `new Function`, `os.execute`, ...) | security | all |

Disable individually:

```lua
require("pair").setup({ suggestions = { disabled_rules = { "R003" } } })
```

## Configuration

Defaults live in [`lua/pair/config/default.lua`](./lua/pair/config/default.lua).
Invalid values are corrected with a warning rather than throwing.

```lua
require("pair").setup({
  enabled = true,
  auto_trigger = true,
  delay_ms = 300,

  filetypes = { "javascript", "typescript", "python", "go", "rust", "lua" },

  analysis = {
    depth = "file",        -- "buffer" | "file" | "project"
    max_lines = 2000,      -- larger buffers are skipped
    enable_treesitter = true,
  },

  suggestions = {
    max_count = 5,
    minimum_confidence = 0.5,
    disabled_rules = {},
  },

  ui = {
    position = "right",    -- "left" | "right"
    width = 0.4,           -- fraction of columns, or an absolute count (> 1)
    height = 15,
    border = "rounded",
    auto_open = true,
  },

  lsp = {
    enabled = true,
    publish_diagnostics = true,
    suppress_overlapping = true,   -- hide suggestions on lines the LSP already flagged
  },
})
```

Every option listed is read by the code and covered by a test; options that did
nothing were removed rather than documented as "reserved for future use". The
full set is documented inline in
[`lua/pair/config/default.lua`](./lua/pair/config/default.lua) and validated in
[`lua/pair/config/init.lua`](./lua/pair/config/init.lua).

## LSP integration

```lua
require("lspconfig").ts_ls.setup({
  on_attach = require("pair").on_attach,
})
```

Suggestions are published to their own diagnostic namespace, so they never
overwrite your language server's diagnostics.

## Development

```bash
make test        # run the Lua suite inside a real Neovim (no external deps)
make smoke       # load as a user would; fails on ANY error output
make eval        # precision/recall over eval/corpus, vs the committed baseline
make eval-update # re-record the baseline (only for reviewed improvements)
make lint        # luacheck, if installed
make format      # stylua --check, if installed
make check       # everything above
```

`make eval` is the guard against "the suggestions changed but nobody knows
whether they improved". Each corpus fixture also declares findings that must
*not* fire; triggering one fails the build.

Tests run inside `nvim --headless -l`, so they exercise the genuine `vim.*` API
rather than a mock.

## Architecture

```
lua/pair/
  init.lua                    public API (setup/attach/detach/analyze/stop)
  health.lua                  :checkhealth pair
  config/
    default.lua               pure defaults table (no vim.* calls)
    init.lua                  merge + validate + active config
  providers/
    init.lua                  provider registry
    rules.lua                 the rule engine as a provider
  core/
    agent.lua                 autocmds, debouncers, apply/dismiss
    context_builder.lua       buffer/file/project context capture
    rules.lua                 the analysis rules (pure functions)
    recommendation_generator.lua  filter -> rank -> dedupe -> truncate -> format
    state_manager.lua         session + per-buffer state, statistics
  ui/rendering_engine.lua     scratch-buffer float panel
  integrations/lsp.lua        LspAttach hooks, diagnostic merging
  skills/                     code_review, code_gen, linter
plugin/pair.lua               user commands (lazy; no require at load)
tests/run.lua                 test entry point
lua/tests/                    7 spec files + harness
```

The public API is the set of functions in `lua/pair/init.lua`; each is annotated
with LuaCATS types and covered by `make test`.

## Privacy

**There is no telemetry and no network code in this plugin at all** — not
disabled-by-default, simply absent. Nothing you type is transmitted, logged to
disk, or sent anywhere. All analysis happens in-process.

Verify it yourself: `grep -rn "http\|curl\|socket\|request" lua/` returns
nothing.

## Repository notes

This repository tracks **working source code only**:

- Documentation, PRDs and issue tickets are kept outside version control
  (see `.gitignore`); `README.md` and `CONTRIBUTING.md` are the tracked docs.
- Code that did not work has been deleted rather than left in the tree. That
  included a JavaScript workspace with no consumer whose every command failed,
  an unwired telemetry subsystem, three speculative LSP helpers, and two config
  options that did nothing. Recover any of it from git history if needed.
- Plugin sources live at the repository root (`lua/`, `plugin/`) because Neovim
  requires those directories on the runtimepath root — a plugin manager cannot
  load them from a subdirectory.

See [CONTRIBUTING.md](./CONTRIBUTING.md) for conventions.

## Branches

- `main` — release
- `first-release` — current integration branch

## License

MIT — see [LICENSE](./LICENSE).
