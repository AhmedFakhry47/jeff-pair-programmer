# neovim-pair-agent

[![ci](https://github.com/AhmedFakhry47/jeff-pair-programmer/actions/workflows/ci.yml/badge.svg?branch=first-release)](https://github.com/AhmedFakhry47/jeff-pair-programmer/actions/workflows/ci.yml)

A pair-programming side panel for Neovim. It watches the buffer you are editing,
runs analysis after you stop typing, and shows ranked suggestions in a floating
panel plus `vim.diagnostic` entries. With an optional local model it also
completes code at the cursor and answers questions about it.

![pair.nvim finding four defects, applying the fixes, and completing an unfinished function](demo/pair-demo.gif)

*A real session, not a mock-up — `./demo/record.sh` reproduces it against an
installed config and a local `qwen2.5-coder:3b`. Two scenes: inherited code,
where it reports six smells and the list is navigated before anything is
applied; and a new function written a line at a time from model completions.
Both files compile afterwards.*

## What it does, and what it doesn't

Worth stating plainly, because the name sets a high expectation:

| | |
|---|---|
| ✅ Flags issues as you type (12 rules, ~0.8ms) | ❌ Does not propose architectures |
| ✅ Applies one fix, a line range, or all of them | ❌ Does not remember across sessions |
| ✅ Completes a line or a whole block at the cursor | ❌ Does not push back on your decisions |
| ✅ Answers questions about your code (~1s) | ❌ Not a substitute for a human pair |
| ✅ Learns which suggestions *you* accept | |

It is a strong context-aware assistant. It is not a peer. A 3B local model has
limits, and this README would rather say so than imply otherwise.

```
make check    # lint + format + test (361 assertions) + smoke + eval
```

**v0.2.0** — verified in CI on Neovim **0.10.4, 0.11.3, stable and nightly**.

Versioned 0.x on purpose: it works and is tested, but the eval corpus is small
(4 files), there is no completion benchmark yet, and the interactive UI has had
only light exercise. 1.0 should mean "interfaces stable and measured".

## Requirements

- Neovim **0.10+** — enforced at `setup()` and verified in CI on 0.10.4,
  0.11.3, stable and nightly. (`vim.system`, `vim.fs.joinpath` and
  `vim.list_slice` are used unguarded; 0.9 genuinely cannot run this.)
- **No mandatory dependencies.**
- Optional, feature-detected: `nvim-treesitter` (better context), `nvim-lspconfig`
  (diagnostic merging).
- Optional, for the model features: [ollama](https://ollama.com).
- Optional, for *training* the ranker only: [uv](https://docs.astral.sh/uv/).
  The plugin never needs Python at runtime — a test enforces that.

## Installation

### Setup script

From a clone, this checks your Neovim version, verifies the plugin loads,
installs the dev tooling and runs the test suite:

```bash
./scripts/setup.sh              # safe: changes nothing outside dev tooling
./scripts/setup.sh --check      # report only
./scripts/setup.sh --dry-run    # show what would happen
```

Optional extras, each behind its own flag so nothing invasive happens by
default:

| Flag | Does |
|------|------|
| `--with-model` | Installs ollama and pulls `qwen2.5-coder:3b` (~2GB) |
| `--with-config` | Writes a lazy.nvim spec to `~/.config/nvim/lua/plugins/pair.lua` (backs up any existing file) |
| `--dev` | `uv sync` for the Python sidecar (ranker training) |
| `--all` | All of the above |

`make setup` and `make setup-all` are shorthands.

### lazy.nvim

```lua
{
  "AhmedFakhry47/jeff-pair-programmer",
  main = "pair",           -- REQUIRED: the module is `pair`, not the repo name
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

> **`main = "pair"` is not optional for lazy.nvim.** Without it lazy derives the
> module name from the repository (`jeff-pair-programmer`) and calls
> `require("jeff-pair-programmer").setup(opts)`, which does not exist — the
> plugin then loads but `setup()` never runs, so no autocmds are registered and
> no suggestions appear. `packer` users calling `setup()` in `config` are
> unaffected.

Verify the install with `:checkhealth pair`.

## Usage

1. Open a file in a supported filetype (`:checkhealth pair` lists them).
2. Type. Analysis runs `delay_ms` after you stop (300ms by default).
3. Suggestions appear in the panel on the right and as diagnostics in the gutter.
4. `<leader>ap` focuses/toggles the panel; inside the panel use `j`/`k` to move,
   `<CR>` to apply or jump, `x` to dismiss, `q` to close.

Suggestions marked `*` carry a fix. There are two ways to apply one:

- **Without leaving your code** (usually what you want while typing):
  `<leader>aj` / `<leader>ak` to select, `<leader>aa` to apply.
- **From inside the panel:** `<leader>af` to focus it, `j`/`k` to move, `<CR>`
  to apply, `q` to return the cursor to your code.
- **Inline, where the cursor is:** model completions also render as ghost text
  at the cursor.

Whole thing or one line, on both surfaces:

| | whole suggestion | one line of it |
|---|---|---|
| from your code | `<leader>aa` | `<leader>al` |
| inline, in insert mode | `<Tab>` | `<C-l>` |

A suggestion that is right for three lines and wrong after that is still worth
having. `<M-Down>` walks the highlight down the proposal and `<C-l>` takes
everything down to it — the lines are sequential code, so taking line three
means taking one through three. The remainder stays on offer.

Either way it is a single undoable edit. Unmarked suggestions have no safe
mechanical fix, so applying jumps to the line instead - the panel footer says
which.

### Two panels, or one

`ui.layout = "split"` puts them in separate windows, because they are
different kinds of thing:

- **suggestions** (top) — what the model proposes for the cursor. Usually one
  entry.
- **code quality** (bottom) — what is wrong with the code you already have:
  dead code, nested loops, complexity, debug statements, with the reasoning.

Ranking a completion against "7 parameters" in one list is meaningless, and a
noisy file could push the completion off the bottom. `max_count` applies per
panel in the split layout. Default is `"single"`, which is one list of
everything.

Model completions appear twice, deliberately: as ghost text at the cursor,
where you can read them in context, and in the panel, where they sit alongside
the rule findings. One suggestion, two surfaces.

> **`<Tab>` is contested.** nvim-cmp, blink.cmp and others claim it. If it is
> already mapped in insert mode the plugin leaves it alone, says so once, and
> binds nothing — pick a free key with `ui.ghost.accept_key`. Neovim's own
> built-in `<Tab>` mapping does not count as taken; the fallthrough re-sends
> the key so the default still runs.

### Commands

| Command | Description |
|---------|-------------|
| `:PairAnalyze` | Analyse the current buffer immediately |
| `:PairApplyLine` | Apply one line of the suggestion on the cursor line |
| `:PairApplyRange` | Apply every rule fix starting in a range: `:42PairApplyRange`, `:10,20PairApplyRange`, `:'<,'>PairApplyRange` |
| `:PairApplyAll` | Apply every rule fix in the buffer, as one undo step |
| `:PairFocus` | Move the cursor into a panel — `:PairFocus quality` |
| `:PairResize` | Adjust without restarting — `:PairResize suggestions 12`, `width 0.5`, `quality +4`, `show`, `reset` |
| `:PairToggle` | Toggle the suggestion panel |
| `:PairExplain` | Print full detail for the selected suggestion |
| `:PairPause` / `:PairResume` | Pause / resume suggestions for the session |
| `:PairChat [question]` | Open the chat buffer, optionally with a question |
| `:PairAsk {question}` | Ask about the selected lines (visual mode) |
| `:PairFeedback` | Show the feedback log path and size |
| `:PairFeedbackClear` | Delete the feedback log |
| `:PairSkill {name}` | Run a skill (`code-review`, `code-gen`, `linter`) |
| `:PairStop` | Remove all hooks and tear the agent down |
| `:PairDebug` | Dump plugin state for bug reports |

### Keymaps

Global keymaps are `<leader>`-prefixed only. **Bare motions like `j`, `k`, `[`
and `]` are never remapped globally** — navigation keys are buffer-local to the
suggestion panel.

| Scope | Key | Action |
|-------|-----|--------|
| global | `<leader>aa` | **Apply the selected suggestion, without leaving your code** |
| global | `<leader>al` | Apply **one line** of the suggestion on the cursor line |
| global | `<leader>aA` | Apply every rule fix in the buffer, as one undo step |
| global | `<leader>af` | Focus a panel (the one with something to review) |
| global | `<leader>aq` | Focus the code-quality panel directly |
| panel | `+` / `-` | Make the focused pane taller / shorter |
| panel | `>` / `<` | Make both panes wider / narrower |
| insert | `<Tab>` | Accept the whole inline completion (configurable) |
| insert | `<C-l>` | Accept down to the highlighted line (one line by default) |
| insert | `<M-Down>` / `<M-Up>` | Walk the highlight through the proposed block |
| global | `<leader>aj` / `<leader>ak` | Select next / previous suggestion |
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
    glyphs = "ascii",      -- "ascii" | "unicode" (see Rendering below)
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

  -- Suggestion sources, in priority order.
  providers = { "rules" },         -- add "local_llm" to enable the model

  ui = {
    layout = "single",             -- "split" for separate suggestion/quality panes
    width = 0.4,                   -- fraction of the screen, or columns if > 1
    height = 20,                   -- rows, single layout
    suggestion_height = 8,         -- rows for the top pane when split
    quality_height = nil,          -- rows for the bottom pane; nil fills the rest
    -- All of these can be changed live with :PairResize; `:PairResize show`
    -- prints what you arrived at as a snippet to paste back here.
    position = "right",            -- or "left"
    ghost = {
      enabled = true,              -- draw completions at the cursor
      accept_key = "<Tab>",        -- whole block; false to bind nothing
      accept_line_key = "<C-l>",   -- down to the highlighted line
      next_line_key = "<M-Down>",  -- walk the highlight through the block
      prev_line_key = "<M-Up>",
      highlight = "Comment",
    },
  },

  local_llm = {
    enabled = false,               -- opt-in; nothing is sent until you set this
    endpoint = "http://localhost:11434",
    model = "qwen2.5-coder:3b",
    timeout_ms = 1000,            -- once the model is resident
    cold_timeout_ms = 20000,      -- first request, while it loads
    keep_alive = "10m",           -- keep the model resident (cold load is ~16s)
    max_tokens = 24,              -- one line; ~20ms per extra token
    multiline = false,            -- write a whole block instead of one line
    multiline_timeout_ms = 6000,  -- a block takes 1.8-2.3s; the warm deadline is too tight
    multiline_while_typing = false, -- a block cannot be produced per keystroke
    include_graph = true,         -- name the file's functions in the prompt
    max_prompt_tokens = 1024,
    allow_remote = false,         -- refuse to send code off this machine
  },
})
```

Every option listed is read by the code and covered by a test; options that did
nothing were removed rather than documented as "reserved for future use". The
full set is documented inline in
[`lua/pair/config/default.lua`](./lua/pair/config/default.lua) and validated in
[`lua/pair/config/init.lua`](./lua/pair/config/init.lua).

## Local model completions (optional)

Off by default. With a local [ollama](https://ollama.com) daemon:

```bash
ollama pull qwen2.5-coder:3b
```

```lua
require("pair").setup({
  providers = { "rules", "local_llm" },
  local_llm = { enabled = true, model = "qwen2.5-coder:3b" },
})
```

The plugin then asks the model for a fill-in-middle completion at your cursor,
alongside the rule findings. Completions are applyable with `<CR>` like any
other suggestion; applying inserts the first line.

**Measured on an Apple M4 / 24GB with `qwen2.5-coder:3b` (4-bit):**

| | |
|---|---|
| Cold model load | ~16s — the plugin pre-warms on `setup()` to avoid this |
| Warm, end to end through the plugin | **~105ms** |
| Context capture + prompt build | <2ms |
| Fixed request overhead | ~100ms |

The **first** request after startup may take seconds while the model loads;
`setup()` pre-warms to avoid it, but a request can still race the load, so the
first deadline is `cold_timeout_ms` and later ones are `timeout_ms`.

Latency tracks **tokens generated** at roughly 50 tok/s, not request overhead.
Because only the first line of a completion is ever applied, `\n` is in the
default `stop` list and `max_tokens` is 24: the model returns one line in
~130ms instead of spending ~1.6s generating 64 tokens that get discarded.

Raising `max_tokens` or removing the newline stop costs roughly 20ms per extra
token, so leave them alone unless you want multi-line output.

Nothing about this is required: with `providers = { "rules" }` the plugin
performs no network I/O at all.

## Multi-line completions

Off by default, because latency tracks tokens generated (~130ms for one line,
~1.6s for a block):

```lua
require("pair").setup({ local_llm = { enabled = true, multiline = true } })
```

Applying then inserts the whole block, **re-indented to your buffer** - tabs if
you use tabs, `shiftwidth` spaces if you use spaces - as a single undo step.
Output is bounded to the block being written: a non-blank line back at column 0
means the model has left your function, and the rest is discarded.

Measured on a real file, completing inside an empty function body:

```python
def totals_by_customer(path):
    rows = load_rows(path)        # <- called an existing function in the file
    totals = {}
    for row in rows:
        customer = row['customer']
        total = totals.get(customer, 0)
        total += float(row['amount'])
        totals[customer] = total
    return totals
```

It called `load_rows` rather than inventing a helper because the prompt carries
a summary of the file's functions (`include_graph`, from the function graph).

## Conversation

With the local model enabled you can also talk to it:

```vim
:PairChat                        " open the chat buffer
:PairChat why is this slow?      " open and ask immediately
:'<,'>PairAsk explain this       " ask about a visual selection
```

Inside the chat buffer: `<CR>` sends, `<C-c>` cancels a streaming answer,
`<C-l>` clears the conversation, `q` closes. Answers stream in as they are
generated. `<leader>ax` on a selected suggestion opens a conversation about
that specific finding.

The first message carries the code around your cursor, and prior turns are
retained so follow-ups work. History is trimmed oldest-first at
`chat.max_history_tokens` so the context window cannot overflow.

**Honest scope:** this is question-answering with code context. A 3B local model
will not propose architectures or remember decisions across sessions. It is
useful for "why is this flagged?", "what does this regex do?", "is there a
simpler way to write this?".

## Learning from your feedback (optional)

Off by default. When enabled, each suggestion's outcome (accepted / rejected /
ignored) is appended to a local JSONL log:

```lua
require("pair").setup({ feedback = { enabled = true } })
```

**Only features are recorded, never source text.** Line content and file paths
are hashed; a test asserts a known secret string in a buffer never appears in
the log. `:PairFeedback` shows the path and record count, `:PairFeedbackClear`
deletes it. Nothing is transmitted — it is a local file.

With ~200 records you can train an acceptance ranker:

```bash
cd tools && uv run pair-ranker train       # writes ranker.json
uv run pair-ranker inspect ranker.json     # readable weights
```

The plugin then replaces each rule's hand-written `confidence` (a constant
someone typed) with a learned probability that *you* accept it, so
`minimum_confidence` becomes meaningful.

This is a ~30-coefficient logistic regression, not a neural network: it trains
on a few hundred examples without overfitting, its weights are inspectable, and
the plugin scores it in **pure Lua with no Python at runtime**. Training
**refuses to ship a model that loses to a per-rule accept-rate baseline** —
adding a model that is worse than counting is worse than adding nothing.

## Demo

A 14-slide deck whose every panel, completion and timing is captured from a
real run - not written by hand:

```bash
./demo/present.sh            # slides (brew install presenterm for slide-by-slide)
./demo/present.sh --live     # walk the scenarios in Neovim, one at a time
./demo/capture.sh --model    # re-capture real output
python3 demo/build.py        # rebuild slides.md from the template + captures
```

`demo/slides.md` is **generated**. Edit `demo/slides.template.md` instead; the
build fails if a captured block is missing, so the deck cannot drift away from
what the tool actually does.

## Rendering

The panel uses **only ASCII by default**. A font missing a glyph renders it as
`?`, which looks like a bug, so `...` and `|` are used instead of `…` and `·`.
If you run a Nerd Font and prefer the nicer separators:

```lua
require("pair").setup({ ui = { glyphs = "unicode" } })
```

The window border defaults to `"single"` for the same reason; `"rounded"` needs
box-drawing corners that some terminals and fonts lack.

If you see `?` characters **outside** this plugin — in your statusline or
tabline — that is a missing Nerd Font in your terminal, not something this
plugin can fix. Install one (e.g.
`brew install --cask font-jetbrains-mono-nerd-font`) and select it in your
terminal's profile settings.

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
make test         # 361 assertions in a real Neovim (no external deps)
make smoke        # load as a user would; fails on ANY error output
make eval         # precision/recall over eval/corpus vs the committed baseline
make eval-update  # re-record the baseline (only for reviewed improvements)
make lint         # luacheck
make format       # stylua --check
make ranker       # train the acceptance ranker from your feedback log
make sidecar-test # Python sidecar smoke test
make check        # lint + format + test + smoke + eval
```

Tests run inside `nvim --headless -l`, so they exercise the genuine `vim.*` API
rather than a mock. 14 spec files, plus a 4-file labelled corpus for `eval`.

`make eval` is the guard against "the suggestions changed but nobody knows
whether they improved". Each corpus fixture also declares findings that must
*not* fire; triggering one fails the build.

**`make lint` and `make format` skip with a notice when the tools are missing
locally, but fail hard when `CI` is set.** Five consecutive red CI runs once
went unnoticed because a local `make check` silently skipped them.

Install the tooling (note that luacheck must be built against LuaJIT — the
default `luarocks install luacheck` produces a binary that cannot load):

```bash
brew install neovim stylua luajit luarocks
luarocks --lua-dir=/opt/homebrew/opt/luajit --lua-version=5.1 install luacheck
export PATH="$HOME/.luarocks/bin:$PATH"
```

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
    local_llm.lua             fill-in-middle completions
    chat.lua                  streaming conversation
  chat/init.lua               chat buffer
  core/
    agent.lua                 autocmds, debouncers, apply/dismiss
    context_builder.lua       buffer/file/project context capture
    rules.lua                 the analysis rules (pure functions)
    recommendation_generator.lua  filter -> rank -> dedupe -> truncate -> format
    state_manager.lua         session + per-buffer state, statistics
    prompt.lua                FIM prompt construction under a token budget
    feedback.lua              local, hashed outcome log
    ranker.lua                scores ranker.json in pure Lua
  ui/rendering_engine.lua     scratch-buffer float panel
  integrations/lsp.lua        LspAttach hooks, diagnostic merging
  skills/                     code_review, code_gen, linter
plugin/pair.lua               12 user commands (lazy; no require at load)
lua/tests/                    14 spec files + harness
tests/run.lua                 test entry point

eval/
  corpus/                     labelled fixtures (.expected.json sidecars)
  run.lua                     precision/recall runner
  baseline.json               committed baseline; regressions fail the build

tools/                        Python sidecar, uv-managed, DEV-TIME ONLY
  src/pair_tools/ranker/      trains ranker.json; emits data, never executes

.github/workflows/ci.yml      Neovim matrix + lint + sidecar
```

The public API is the set of functions in `lua/pair/init.lua`; each is annotated
with LuaCATS types and covered by `make test`.

## Privacy

**No telemetry, no analytics, no remote logging — ever.** There is no code in
this plugin that reports usage anywhere.

Buffer content is a separate question, and the honest answer depends on your
configuration:

| Configuration | What leaves your editor |
|---------------|-------------------------|
| **Default** (`local_llm.enabled = false`) | **Nothing.** All analysis is in-process pattern matching. |
| `local_llm.enabled = true` | The cursor window (up to `max_prompt_tokens`) is sent to your **local** model daemon, by default `http://localhost:11434`. It does not leave the machine. |
| `local_llm.allow_remote = true` | Buffer content is sent to whatever host you configured. Unsupported, and `:checkhealth pair` reports it as an error. |

A non-localhost endpoint is **refused** unless you explicitly set
`allow_remote = true`; a test asserts this, and another asserts the default
configuration makes zero requests.

`:checkhealth pair` always states what is sent where, so you never have to read
the source to find out.

> Earlier versions of this README claimed there was "no network code at all".
> That stopped being true when the local model provider was added, so the claim
> was rewritten in the same commit rather than left to rot.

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

- `main` — released code
- `first-release` — integration branch, merged into `main` at each release

## License

Apache License 2.0 — see [LICENSE](./LICENSE) and [NOTICE](./NOTICE).

**You may** use, modify, redistribute and sell this software, including inside
closed-source products, without asking permission or paying anything.

**You must**, if you redistribute it or a derivative:

- keep the copyright notice and the contents of [NOTICE](./NOTICE), which is
  what credits the author — this is the attribution requirement, and it is a
  licence condition rather than a courtesy (Apache-2.0 §4);
- include a copy of the licence;
- state which files you changed.

Apache-2.0 also grants patent rights from contributors, and is compatible with
GPLv3 but **not** GPLv2.

> Copyright 2026 Ahmed Fakhry. If you build on this, keeping NOTICE intact is
> all the credit that is asked for.
