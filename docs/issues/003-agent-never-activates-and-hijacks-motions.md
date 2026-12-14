# Issue: Agent never activates, and globally remaps `j`/`k`/`[`/`]`

**Issue ID:** ISS-003
**Status:** Resolved
**Priority:** P0
**Type:** Bug
**Created:** 2025-01-01
**Author:** Jeff
**Assignee:** Jeff
**Labels:** bug, blocker, neovim-pair-agent, ux, keymaps

---

## Summary

Two independent defects in `core/agent.lua`: the supported-filetype list was
built from undefined identifiers so the agent could never activate, and the
keymap setup hijacked four core Neovim motions globally. Covers **D-20, D-21**.

---

## Problem Description

**What is the problem?**

*D-20* — `agent.lua:148-160` listed filetypes as bare identifiers:

```lua
local supported = { javascript, typescript, python, ... }  -- all nil
return vim.tbl_contains(supported, filetype)               -- always false
```

Unquoted identifiers are `nil` in Lua, so the table was a list of nils and
`is_supported_filetype()` returned `false` for every buffer.

*D-21* — `agent.lua:166-180` mapped `j`, `k`, `[` and `]` in **normal mode,
globally**. Down, up, and both bracket-motion prefixes would have stopped working
editor-wide the moment the plugin loaded.

**Expected Behavior:**
The agent activates for configured filetypes, and never alters keys outside its
own panel.

**Current Behavior:**
Never activates. Had D-10 (ISS-002) been fixed alone, the plugin would instead
have broken basic cursor movement.

**Reproduction Steps:**
```
1. Fix ISS-002 so the plugin loads
2. Open any .js file -> no suggestions, ever
3. Call agent.setup_keymaps(), then press j -> cursor does not move down
```

**Environment:**
- Neovim: any
- Affects every filetype and every buffer

---

## Impact Assessment

**Severity:** Critical

**Affected Users:**
- [x] All users

**Business Impact:**
- [x] Customer experience — D-21 would be an instant uninstall; remapping `j`/`k`
      is among the most hostile things a Neovim plugin can do
- [x] Operational efficiency — D-20 makes the whole product inert

---

## Proposed Solution

**Solution Description:**
Source filetypes as strings from config, and scope all navigation keymaps to the
suggestion panel buffer.

**Technical Approach:**
- Move the filetype list into `config/default.lua` as quoted strings, and
  precompute a lookup set (`_filetype_set`) during validation for O(1) checks.
- Expose `config.supports_filetype(ft)`.
- Split keymaps into two groups:
  - `keymaps.panel` — applied with `{ buffer = panel_buf }`, so `j`/`k` are only
    rebound inside the plugin's own scratch buffer.
  - `keymaps.global` — `<leader>`-prefixed only (`<leader>ap`, `<leader>ax`,
    `<leader>ai`).
- Any keymap entry may be set to `false` to skip it.

**Alternative Solutions Considered:**
- [x] Keep global `j`/`k` but only while suggestions exist: rejected — modal
      remapping of motions is unpredictable and still surprising.
- [x] Use `<Tab>`/`<S-Tab>` globally: rejected — commonly owned by completion.

---

## Acceptance Criteria

**Definition of Done:**
- [x] Code written and tested
- [x] Tests passing
- [x] Documentation updated (README + configuration.md keymap tables)

**Acceptance Criteria:**
- [x] `filetypes` is a list of strings, overridable via `setup()`
- [x] `maparg("j", "n") == ""` after `setup()` — asserted by a regression test
- [x] Same assertion for `k`, `[`, `]`
- [x] Panel keys are present in `nvim_buf_get_keymap(panel_buf, "n")`
- [x] Suggestions actually appear for a supported filetype
- [x] Unsupported filetypes are refused by `attach()`

---

## Testing Plan

**Test Cases:**
- [x] `integration_spec`: "never remaps bare j/k globally" (regression guard)
- [x] `integration_spec`: "maps panel keys buffer-locally only"
- [x] `integration_spec`: "attaches to a supported filetype"
- [x] `integration_spec`: "refuses unsupported filetypes"
- [x] `config_spec`: "builds a filetype lookup set"

**Test Data:** buffers with filetypes `javascript` (supported) and `sql`
(unsupported).

---

## Rollback Plan

Revert the keymap block only; the filetype fix is independent and safe to keep.

---

## Related Issues/PRDs

- [x] PRD: `./../prd/002-repository-remediation.md` (D-20, D-21)
- [x] Depends on: ISS-002 (defect was unobservable until the plugin loaded)

---

## Notes

The `maparg` assertion is deliberately written as a *regression guard*, not a
feature test: the failure mode it prevents (silently stealing motions) is far
worse than having no plugin at all.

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
| 2025-01-01 | Jeff | Resolved — regression tests added |
