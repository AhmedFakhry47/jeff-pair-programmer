# API Reference

Every function listed here exists and is covered by the test suite
(`make test`). Nothing is aspirational.

## `require("pair")`

| Function | Returns | Description |
|----------|---------|-------------|
| `setup(opts?)` | `pair` | Validate options and start the agent. Idempotent: a second call tears down the previous augroup, keymaps and panel first. |
| `attach(bufnr?)` | `boolean` | Attach to a buffer. Returns `false` for unsupported filetypes, special buffers (`buftype ~= ""`), oversized buffers, or when already attached. |
| `detach(bufnr?)` | — | Dispose the buffer's debouncer, clear its diagnostics and state. |
| `on_attach(client, bufnr)` | — | Helper for `lspconfig`'s `on_attach`. |
| `analyze(bufnr?)` | `Suggestion[]` | Analyse immediately, bypassing the debounce window. |
| `toggle()` | — | Toggle the suggestion panel. |
| `resume()` | — | Clear the paused flag and re-analyse. |
| `stop()` | — | Remove all autocmds, dispose the panel, stop the agent. |
| `debug_info()` | `table` | State snapshot used by `:PairDebug` and `:checkhealth pair`. |
| `version` | `string` | Plugin version. |

Submodules are lazily resolved as fields: `pair.core`, `pair.agent`, `pair.ui`,
`pair.config`, `pair.integrations`, `pair.skills`, `pair.state`, `pair.telemetry`.

```lua
local pair = require("pair")
pair.setup({ delay_ms = 150 })

local suggestions = pair.analyze()
for _, s in ipairs(suggestions) do
  print(s.rule, s.severity, s.lnum, s.title)
end
```

## Suggestion shape

```lua
{
  index      = 1,                 -- position in the current list
  rule       = "R001",            -- rule id
  title      = "Debug statement left in source",
  category   = "best_practices",  -- critical|security|performance|best_practices|style
  severity   = "warning",         -- error|warning|info|hint
  confidence = 0.9,               -- 0.0 - 1.0
  lnum       = 12,                -- 1-indexed line
  text       = 'console.log(x);', -- the offending line, trimmed
  reason     = "Debug output tends to leak into commits and production logs.",
  code       = nil,               -- optional replacement snippet
}
```

## `require("pair.config")`

| Function | Description |
|----------|-------------|
| `setup(opts?)` | Deep-merge over defaults, validate, activate. Returns `config, warnings`. Lists (e.g. `filetypes`) are replaced, maps are merged. |
| `set_default(opts?)` | Historical alias for `setup`. |
| `get()` | The active configuration table. |
| `reset()` | Restore pristine defaults (used by tests). |
| `supports_filetype(ft)` | `boolean`, O(1) lookup. |
| `defaults` | The untouched defaults table. |

Reading values directly also works: `require("pair.config").delay_ms`.

Invalid values never throw — they are corrected and reported through the
`warnings` list, which `setup()` surfaces via `vim.notify`.

## `require("pair.core.agent")`

| Function | Description |
|----------|-------------|
| `start()` / `stop()` | Lifecycle. `start()` is a no-op when already running. |
| `is_running()` / `is_attached(bufnr)` | State queries. |
| `attach(bufnr)` / `detach(bufnr)` | Per-buffer lifecycle. |
| `analyze(bufnr?)` | Capture context, generate, publish diagnostics, render. |
| `schedule_analysis(bufnr)` | Queue an analysis behind the per-buffer debouncer. |
| `is_supported_filetype(bufnr)` | `boolean`. |
| `accept()` / `reject()` | Act on the panel's selected suggestion. |
| `ignore_all()` / `explain()` | Pause suggestions / print full detail. |
| `register_hooks()` / `setup_keymaps()` | Called by `start()`. |
| `diagnostic_namespace` | The namespace suggestions are published to. |

## `require("pair.core.context_builder")`

| Function | Description |
|----------|-------------|
| `capture(bufnr?)` | Context at the configured `analysis.depth`. |
| `capture_buffer(bufnr)` | Lines (capped at `analysis.max_lines`), cursor, filetype, `truncated` flag. |
| `capture_file(bufnr)` | Path, name, size, line count. |
| `capture_project(bufnr)` | Project root, matched marker, attached LSP servers. |
| `capture_workspace()` | Loaded buffers with names. |
| `detect_language(bufnr)` | Filetype, falling back to the file extension. |
| `get_treesitter_info(bufnr)` | Parser info, or `nil` when unavailable. |
| `get_cursor(bufnr)` | `{ line = 1-indexed, col = 0-indexed }`. |
| `find_project_root(path?)` | `root, marker` via `vim.fs.find`, or `nil, nil`. |

## `require("pair.core.recommendation_generator")`

| Function | Description |
|----------|-------------|
| `generate(context)` | Full pipeline. Returns `{}` for a nil/malformed context. |
| `collect(context)` | Run every enabled rule; a throwing rule is reported, not fatal. |
| `filter_by_confidence(list, threshold)` | |
| `rank(list, priority)` | Priority asc, then confidence desc, then line asc. |
| `deduplicate(list)` | Keyed on `rule:lnum:title`. |
| `truncate(list, max)` | |
| `format(list)` | Normalise to the suggestion shape above. |

## `require("pair.core.rules")`

Each rule is a pure function `(context) -> Suggestion[]` and makes no `vim.*`
calls: `debug_statements`, `unowned_todo`, `long_functions`, `loose_equality`,
`risky_eval`. `rules.all` is the registry (`{ id, run }`).

## `require("pair.core.state_manager")`

| Function | Description |
|----------|-------------|
| `initialize()` / `get_state()` | `get_state()` never returns nil. |
| `register_buffer(bufnr, language?)` | Idempotent. |
| `get_buffer_state(bufnr)` | `{}` when unknown. |
| `set_suggestions(bufnr, list)` / `get_suggestions(bufnr)` | |
| `accept_suggestion(bufnr, s)` / `reject_suggestion(bufnr, s)` | |
| `ignore_all(bufnr)` / `resume()` / `is_ignoring()` | |
| `get_statistics()` | Counters plus `session_duration_ms` and `acceptance_rate`. |
| `session_duration_ms()` | Monotonic; never negative. |
| `update_preferences(key, value)` / `get_preference(key)` | |
| `cleanup_buffer(bufnr)` | Called on `BufDelete`. |

## `require("pair.ui.rendering_engine")`

| Function | Description |
|----------|-------------|
| `setup(opts?)` | Resets panel state. **Opens no window.** |
| `open()` / `close()` / `toggle()` / `is_open()` | The panel never takes focus on open. |
| `render()` | Redraw from `state.suggestions`. |
| `show_recommendations(list, source_bufnr?)` | Store and render (honours `ui.auto_open`). |
| `current_suggestion()` / `move(delta)` / `remove(index)` | |
| `goto_suggestion(s?)` | Jump the *source* window to the line. |
| `apply_panel_keymaps(buf)` | Buffer-local maps only. |
| `dispose()` | Close the window and delete the scratch buffer. |

The panel always owns a scratch buffer created with
`nvim_create_buf(false, true)`; it never writes into your buffer.

## `require("pair.integrations.lsp")`

| Function | Description |
|----------|-------------|
| `setup()` | Registers `LspAttach` / `LspDetach`. |
| `on_attach(client, bufnr)` | lspconfig helper. |
| `get_clients(filter?)` | `vim.lsp.get_clients` with a 0.9 fallback. |
| `get_lsp_diagnostics(bufnr)` | Everything except pair's own namespace. |
| `diagnostics_overlap(a, b)` | Same-line predicate. |
| `suppress_overlapping(bufnr, list)` | Drop suggestions the LSP already reported. |
| `merge_diagnostics(bufnr?)` | LSP first, then non-overlapping suggestions. |
| `has_capability(client, cap)` / `send_notification(method, params)` | |
| `teardown()` | Remove the augroup. |

## `require("pair.skills")`

| Function | Description |
|----------|-------------|
| `initialize()` | Load the built-in skills. Safe to call repeatedly. |
| `register(name, module)` | `ok, err`. Requires `module.execute`. |
| `unregister(name)` / `get_available()` / `list()` | |
| `execute(name, args?)` | Never throws; unknown skills return `{ ok = false, error = ... }`. |

Built-ins: `code-review` (run the rule set and summarise), `code-gen` (template
snippets), `linter` (summarise existing diagnostics by severity and source).

## `require("pair.core.telemetry")`

Disabled by default, in-memory only, **no network transport exists**:
`initialize`, `is_enabled`, `enable`/`opt_in`, `disable`/`opt_out`, `track`,
`get_events`, `clear_data`, `collect_session_data`.
