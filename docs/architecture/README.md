# Architecture Documentation

System architecture and technical decisions.

> Previous versions of this page linked to `system-architecture.md`,
> `data-model.md` and `api-design.md`. **Those documents were never written.**
> The links have been removed rather than left dangling; the content that does
> exist is linked below.

## Current architecture

The repository contains one working product: **neovim-pair-agent**, a Lua Neovim
plugin. Its architecture is documented with the code:

- [Module map](../../neovim-pair-agent/docs/index.md#module-map)
- [API reference](../../neovim-pair-agent/docs/api.md) — every public function
- [Configuration model](../../neovim-pair-agent/docs/configuration.md) — merge and validation semantics

### Data flow

```
autocmd (TextChanged/BufEnter)
  -> agent.schedule_analysis(bufnr)        per-buffer Debouncer (delay_ms)
    -> context_builder.capture(bufnr)      buffer | file | project depth
      -> recommendation_generator.generate(context)
         rules.all -> filter_by_confidence -> deduplicate -> rank -> truncate -> format
        -> state_manager.set_suggestions(bufnr, list)
        -> vim.diagnostic.set(pair_ns, bufnr, ...)
        -> rendering_engine.show_recommendations(list, bufnr)   scratch-buffer float
```

### Recorded decisions

From [PRD 002 §10](../prd/002-repository-remediation.md#10-technical-considerations):

| ID | Decision | Rationale |
|----|----------|-----------|
| AD-1 | JS module system (CJS vs ESM) | **Open** — see [ISS-011](../issues/011-decide-fate-of-src-workspace.md) |
| AD-2 | Core Lua modules are dot-called with an explicit module table; only lifecycle objects (Debouncer) use metatables and colon-calls | Mixing the two caused defects D-22 … D-27 (`self` is nil in dot-called functions) |
| AD-3 | Tests run inside `nvim --headless -l`, not busted + a `vim` mock | Exercises the real API; zero external dependencies |
| AD-4 | Suggestion engine is rule-based and synchronous, but the agent ↔ generator boundary stays async-ready | Lets an LLM backend slot in later without restructuring |

### Principles

1. **Modularity** — rules are pure functions of the context with no `vim.*`
   calls, so they are unit-testable in isolation.
2. **Fail safe** — every autocmd callback is wrapped in `pcall`; an error
   notifies once per session rather than on every keystroke.
3. **No silent stubs** — a public function is either implemented or absent. The
   five placeholder analyzers that returned `{}` were the repository's original
   failure mode (see [ISS-006](../issues/006-packaging-and-stub-code.md)).
4. **Never touch user data** — the UI owns a scratch buffer; a regression test
   asserts the source buffer is byte-identical after analysis
   ([ISS-005](../issues/005-ui-panel-corrupts-user-buffer.md)).
5. **Degrade, don't crash** — Treesitter, Telescope and LSP are feature-detected
   and optional.

## Planned

Not yet written. Listed here as intent, **not** as existing documents:

- Data model for persisted learning/preferences (currently in-memory only)
- Async boundary design for an LLM suggestion backend (AD-4)
- JS workspace architecture — blocked on [ISS-011](../issues/011-decide-fate-of-src-workspace.md)
