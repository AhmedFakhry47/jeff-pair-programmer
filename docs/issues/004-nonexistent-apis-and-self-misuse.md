# Issue: Calls to non-existent Neovim APIs and `self` misuse in dot-called functions

**Issue ID:** ISS-004
**Status:** Resolved
**Priority:** P0
**Type:** Bug
**Created:** 2025-01-01
**Author:** Jeff
**Assignee:** Jeff
**Labels:** bug, blocker, neovim-pair-agent, api-compatibility

---

## Summary

Core modules called Neovim functions that do not exist in any version, used
`self` inside functions defined with `.`, and merged lists with `table.concat`.
Every analysis path errored. Covers **D-22 … D-27, D-30 … D-36**.

---

## Problem Description

**What is the problem?**

*Invented or deprecated APIs:*

| Call | File | Reality |
|------|------|---------|
| `vim.treesitter.get_local_treesitter_buffer(0)` | `context_builder.lua:94` | Never existed |
| `vim.fn.getbuflinebufn(0)` | `context_builder.lua:114` | Never existed |
| `vim.fn.uuid()` | `state_manager.lua:92` | Never existed |
| `client.diagnostic_set({...})` | `lsp.lua:37,135` | Never existed |
| `vim.lsp.notify(id, ...)` | `lsp.lua` | Never existed |
| `nvim_create_autocmd("LspAttached")` | `lsp.lua:14` | Correct event is `LspAttach` |
| `vim.lsp.get_active_clients()` | `lsp.lua:57,121` | Deprecated in 0.10 |

*Call-convention bugs:*
- `ContextBuilder.capture()` and ~8 siblings were defined with `.` but called
  `self.capture_buffer()` — `self` is `nil`, so every capture raised
  "attempt to index a nil value".
- `Debouncer` methods were defined with `:` on the module while `create()`
  returned a plain table with no metatable, so `d:delay()` was a nil call.

*Logic bugs:*
- `recommendation_generator.generate()` merged suggestion lists with
  `table.concat` — which builds a **string** from a list — and read an undefined
  global `config`.
- `state_manager.end_session()` computed `os.time() - os.clock()`, mixing epoch
  seconds with CPU seconds, producing nonsense durations.
- `state_manager.update_preferences(pref)` assigned the key to itself — a silent
  no-op in the public API.
- `find_project_root()` used `isdirectory()` to test for *files*
  (`package.json`, `Cargo.toml`), so it always walked to `/` and returned `/`.

**Expected Behavior:**
Context capture, generation and LSP integration run without error on Neovim
0.9 - 0.12.

**Current Behavior:**
Every one of those code paths raises on first call.

**Reproduction Steps:**
```
1. Fix ISS-002 and ISS-003
2. :lua require("pair.core.context_builder").capture()
3. Observe: attempt to index a nil value (local 'self')
```

**Environment:**
- Neovim: all versions (the APIs never existed)

---

## Impact Assessment

**Severity:** Critical

**Affected Users:**
- [x] All users

**Business Impact:**
- [x] Customer experience — no analysis can ever run
- [x] Security/Compliance — `update_preferences` silently discarding user
      settings is a trust problem in its own right

---

## Proposed Solution

**Solution Description:**
Replace every invented API with a supported equivalent behind feature detection,
and standardise the call convention per module.

**Technical Approach:**
- **AD-2 convention:** core modules are dot-called with an explicit module table;
  only lifecycle objects (Debouncer) use metatables and colon-calls.
- Treesitter: `pcall(vim.treesitter.get_parser, bufnr)`; `nil` when unavailable.
- File stats: `nvim_buf_line_count` + `vim.fn.getfsize`.
- Session id: `uv.hrtime()` + randomness.
- Durations: single monotonic source (`uv.hrtime()`), never `os.clock`.
- Project root: `vim.fs.find(markers, { upward = true, limit = 1 })`, returning
  `nil` when nothing matches instead of `/`.
- Diagnostics: `vim.diagnostic.set(ns, bufnr, diagnostics)` in a dedicated
  namespace.
- Clients: `vim.lsp.get_clients or vim.lsp.get_active_clients` (0.9 fallback).
- Notifications: try `client:notify(...)` then `client.notify(...)`.
- List merging: a local `extend()` helper, never `table.concat`.
- Version shims: `vim.uv or vim.loop`, `vim.islist or vim.tbl_islist`,
  `vim.health.start or vim.health.report_start`.

**Alternative Solutions Considered:**
- [x] Target 0.10+ only and drop the shims: deferred to OQ-4; shims are cheap.
- [x] Rewrite the modules from scratch: partially taken — `recommendation_generator`
      and `rendering_engine` had >5 defects each and were rewritten rather than
      patched (per the PRD's per-module rewrite allowance).

---

## Acceptance Criteria

**Definition of Done:**
- [x] Code written and tested
- [x] Tests passing
- [x] Documentation updated (`docs/api.md` now lists only functions that exist)

**Acceptance Criteria:**
- [x] No `self` in any dot-called function
- [x] No reference to a non-existent `vim.*` function anywhere
- [x] No deprecation warnings on 0.12 (`make smoke` fails on any stderr)
- [x] `find_project_root` returns `nil` (not `/`) when no marker exists
- [x] `session_duration_ms()` is non-negative and monotonic
- [x] `update_preferences(key, value)` actually persists
- [x] Treesitter absence degrades to `nil`, never an error
- [x] Context capture of a 2,000-line buffer completes in < 50ms

**Acceptance Criteria:**

---

## Testing Plan

**Test Cases:**
- [x] `context_spec`: "captures a buffer without touching `self`"
- [x] `context_spec`: "finds the project root via markers, not isdirectory()"
- [x] `context_spec`: "returns nil (not '/') when no marker exists"
- [x] `context_spec`: "degrades gracefully when no treesitter parser exists"
- [x] `context_spec`: "captures a 2000-line buffer within the latency budget"
- [x] `state_spec`: "initialises with a session id (no vim.fn.uuid)"
- [x] `state_spec`: "reports a non-negative, monotonic session duration"
- [x] `state_spec`: "persists preferences"
- [x] `debounce_spec`: 8 cases incl. coalescing, cancel, dispose, throwing callback
- [x] `generator_spec`: 9 cases covering the whole pipeline
- [x] `make smoke` asserts zero stderr, which catches deprecation warnings

**Test Data:** scratch buffers per language; a 2,000-line Lua buffer for the
latency budget.

---

## Rollback Plan

None viable — the previous code cannot execute. Roll forward only.

---

## Related Issues/PRDs

- [x] PRD: `./../prd/002-repository-remediation.md` (D-22 … D-27, D-30 … D-36)
- [x] Depends on: ISS-002
- [x] Related: ISS-007 (two further defects found while fixing this one)

---

## Notes

`make smoke` failing on *any* stderr output is the durable guard here: it turns
future deprecation warnings into hard CI failures rather than noise users learn
to ignore.

---

## Timeline

| Milestone | Due Date | Status |
|-----------|----------|--------|
| Analysis | 2025-01-01 | Done |
| Implementation | 2025-01-01 | Done |
| Testing | 2025-01-01 | Done |
| Deployment | — | Pending |

---

## Change History

| Date | Author | Change |
|------|--------|--------|
| 2025-01-01 | Jeff | Initial issue, raised from the PRD-002 audit |
| 2025-01-01 | Jeff | Resolved — 0.9/0.10 compat shims still unverified in CI |
