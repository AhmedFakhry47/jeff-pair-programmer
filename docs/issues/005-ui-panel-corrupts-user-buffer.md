# Issue: Suggestion panel opens a window over the user's own buffer

**Issue ID:** ISS-005
**Status:** Resolved
**Priority:** P0
**Type:** Bug
**Created:** 2025-01-01
**Author:** Jeff
**Assignee:** Jeff
**Labels:** bug, blocker, data-loss, neovim-pair-agent, ui

---

## Summary

The rendering engine called `nvim_open_win` on buffer handle `0` — the user's
current buffer — and then wrote suggestion text into it. Had the plugin loaded,
this was a data-loss defect. Covers **D-28, D-29**.

---

## Problem Description

**What is the problem?**

```lua
-- rendering_engine.lua:28-40 (before)
self.suggestion_win = vim.api.nvim_open_win(0, false, {   -- 0 == current buffer
  width = self.width * vim.o.columns,                     -- float, API needs int
  ...
})

-- rendering_engine.lua:57 (before)
vim.api.nvim_buf_set_lines(win_id, 0, -1, false, {...})   -- window id, not buffer
```

Three faults in one path:
1. Buffer `0` means *the current buffer*, so the float displayed — and the writer
   targeted — the file the user was editing.
2. `width = 0.4 * columns` is a float; `nvim_open_win` requires integers.
3. `nvim_buf_set_lines` was passed a **window** handle instead of a buffer handle.

Both window-creating functions also ran during `setup()`, so two floats were
opened at startup before any suggestion existed.

**Expected Behavior:**
Suggestions render into a dedicated scratch buffer, created lazily, that can
never receive user edits or be written to disk.

**Current Behavior:**
Errors on every render; in the paths that did not error, suggestion text would
replace the user's source code.

**Reproduction Steps:**
```
1. Fix ISS-002 and ISS-004
2. Open a file with content
3. Trigger a render
4. Observe: "Invalid buffer id" / float dimensions error, and the panel
   targeting the editing buffer
```

**Environment:**
- Neovim: any

---

## Impact Assessment

**Severity:** Critical

**Affected Users:**
- [x] All users

**Business Impact:**
- [x] Customer experience — a plugin that overwrites source code is unshippable
- [x] Security/Compliance — unintended modification of user data

---

## Proposed Solution

**Solution Description:**
The panel owns its own throwaway buffer and is created on first use, not at
setup.

**Technical Approach:**
- `ensure_buffer()` creates the panel buffer with
  `nvim_create_buf(false, true)` (unlisted + scratch), sets `bufhidden=hide`,
  `filetype=pair-panel`, and names it `pair://suggestions`.
- `geometry()` resolves all dimensions through `math.floor`, clamps width to
  `[20, columns - 2]` and height to `[3, lines - 4]`.
- Supports both fractional width (`0.4`) and absolute columns (`60`).
- `nvim_open_win(buf, false, ...)` — `enter = false`, so focus stays in the code.
- The buffer is `modifiable = false` outside of the render call.
- Highlights use `nvim_buf_set_extmark` in a dedicated namespace.
- `dispose()` closes the window and deletes the scratch buffer; wired to
  `VimLeavePre`.

**Alternative Solutions Considered:**
- [x] Render into a split instead of a float: rejected for now — a float keeps
      the user's window layout untouched. Revisit if users ask for a sidebar.
- [x] Virtual text in the source buffer: rejected — extmarks in the user's buffer
      are harder to reason about for multi-line explanations.

---

## Acceptance Criteria

**Definition of Done:**
- [x] Code written and tested
- [x] Tests passing
- [x] Documentation updated

**Acceptance Criteria:**
- [x] Panel always uses a buffer from `nvim_create_buf(false, true)`
- [x] The source buffer is **byte-identical** before and after analysis
- [x] `setup()` opens no window at all
- [x] All geometry values passed to the API are integers
- [x] `nvim_buf_set_lines` only ever receives buffer handles
- [x] Opening the panel does not move the cursor out of the code window
- [x] `q` / `<Esc>` close the panel (buffer-local)

---

## Testing Plan

**Test Cases:**
- [x] `integration_spec`: "never writes into the source buffer" — captures the
      lines before analysis and asserts `deep_equal` afterwards, plus
      `ui.state.buf ~= source_bufnr`
- [x] `integration_spec`: "opens no window during setup"
- [x] `integration_spec`: "maps panel keys buffer-locally only"
- [x] `integration_spec`: "stop() removes hooks and disposes the panel"
- [x] Manual: rendered panel verified headless on a real `.js` file

**Test Data:** a 6-line JavaScript file producing 4 suggestions.

---

## Rollback Plan

Do not roll back. If the panel misbehaves, `ui.auto_open = false` suppresses it
while diagnostics keep working; `:PairStop` removes it entirely.

---

## Related Issues/PRDs

- [x] PRD: `./../prd/002-repository-remediation.md` (D-28, D-29)
- [x] Depends on: ISS-002

---

## Notes

The "never writes into the source buffer" test is the single most important
assertion in the suite. It is written to fail loudly if anyone reintroduces a
write path into the user's buffer.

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
| 2025-01-01 | Jeff | Resolved — module rewritten rather than patched |
