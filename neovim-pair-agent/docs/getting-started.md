# Getting Started

## Prerequisites

- Neovim **0.9.0+** (tested on 0.12)
- A plugin manager (lazy.nvim, packer.nvim) *or* a local checkout on your
  `runtimepath`

There are **no mandatory dependencies**. Treesitter, Telescope and lspconfig are
optional and feature-detected — the plugin degrades gracefully without them.

## Install

### lazy.nvim

```lua
{
  "jeff-pair/neovim-pair-agent",
  event = "VeryLazy",
  opts = {},
}
```

### packer.nvim

```lua
use({
  "jeff-pair/neovim-pair-agent",
  config = function()
    require("pair").setup({})
  end,
})
```

### Local checkout (no plugin manager)

```lua
vim.opt.runtimepath:append("/path/to/neovim-pair-agent")
require("pair").setup({})
```

## Verify the install

```vim
:checkhealth pair
```

You should see Neovim version, whether `setup()` has run, the active
configuration, whether the current filetype is supported, optional dependency
status and the registered skills.

Quick manual check from a shell:

```bash
nvim --headless --clean --cmd "set rtp+=/path/to/neovim-pair-agent" \
  -c "lua require('pair').setup({})" -c "qa!"
```

It should print nothing and exit 0.

## First run

1. `nvim demo.js`
2. Paste:

   ```javascript
   function handleRequest(input) {
     console.log("debug:", input);
     if (input == null) { return; }
     // TODO: validate input
     return eval(input);
   }
   ```

3. Run `:PairAnalyze` (or just keep typing and wait 300ms).

The panel opens on the right:

```
> [E] Dynamic code execution  (R005, 80%)
      line 5: return eval(input);
      -> Dynamic evaluation of input is a common injection vector.
  [W] Debug statement left in source  (R001, 90%)
      line 2: console.log("debug:", input);
      -> Debug output tends to leak into commits and production logs.
  [W] Loose equality comparison  (R004, 70%)
      line 3: if (input == null) { return; }
      -> Prefer === / !== to avoid type coercion surprises.
  [I] TODO without an owner  (R002, 65%)
      line 4: // TODO: validate input
      -> Add an owner or issue id: TODO(name): ...
  <CR> accept  x reject  j/k move  q close
```

The same findings appear as diagnostics in the gutter.

## Navigating suggestions

Global keymaps are `<leader>`-prefixed only; bare motions are never remapped
globally. Navigation keys are **buffer-local to the panel**.

| Where | Key | Action |
|-------|-----|--------|
| anywhere | `<leader>ap` | Toggle the panel |
| anywhere | `<leader>ax` | Explain the selected suggestion |
| anywhere | `<leader>ai` | Pause suggestions |
| in panel | `j` / `k` | Move selection |
| in panel | `<CR>` | Accept — jumps to the line in your code |
| in panel | `x` | Reject |
| in panel | `q` / `<Esc>` | Close |

Customise:

```lua
require("pair").setup({
  keymaps = {
    panel = { accept = "<CR>", reject = "x", next = "j", prev = "k", close = "q" },
    global = { toggle = "<leader>ap", explain = "<leader>ax", ignore = "<leader>ai" },
  },
})
```

Set any entry to `false` to skip that mapping.

## Common configuration

```lua
require("pair").setup({
  delay_ms = 150,                              -- react faster
  filetypes = { "lua", "python" },             -- replaces the default list
  suggestions = { max_count = 3, disabled_rules = { "R003" } },
  ui = { position = "left", width = 50, auto_open = false },
})
```

`filetypes` is a list, so it is **replaced**, not merged. Maps like `ui` are
merged, so you only specify the keys you want to change.

## LSP

```lua
require("lspconfig").lua_ls.setup({
  on_attach = require("pair").on_attach,
})
```

Suggestions go to their own diagnostic namespace and never overwrite your
language server's. With `lsp.suppress_overlapping = true` (default), suggestions
on a line the LSP already flagged are hidden.

## Troubleshooting

**No suggestions appear**

1. `:checkhealth pair` — is the filetype supported, and is the agent running?
2. `:PairDebug` — shows `attached`, `supported` and the suggestion count.
3. `:PairAnalyze` forces an immediate pass (bypasses the debounce).
4. Buffers over `analysis.max_lines` (2000) are skipped by design.
5. Special buffers (`buftype ~= ""`: terminals, help, quickfix) are skipped.
6. Suggestions may be paused — run `:PairResume`.

**The agent feels sluggish**

`delay_ms` is the debounce window: *raise* it to analyse less often (lowering it
analyses more often). Also try `analysis.depth = "buffer"` and a lower
`suggestions.max_count`.

**Something is broken**

`:PairDebug` prints a full state snapshot; include it in bug reports. `:PairStop`
removes every hook and window.

## Next steps

- [Configuration reference](./configuration.md)
- [API reference](./api.md)
- [Documentation index](./index.md)
