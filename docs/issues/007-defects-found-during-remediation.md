# Issue: Two defects introduced/surfaced during remediation

**Issue ID:** ISS-007
**Status:** Resolved
**Priority:** P1
**Type:** Bug
**Created:** 2025-01-01
**Author:** Jeff
**Assignee:** Jeff
**Labels:** bug, neovim-pair-agent, found-by-tests

---

## Summary

Two defects that did not exist in the original audit and were caught by the new
test suite before release: a metatable field shadowing a method, and buffer
state keyed on a literal `0`. Covers **D-50, D-51**.

---

## Problem Description

**What is the problem?**

*D-50 — field shadows method.* The rewritten debouncer used
`Debouncer.__index = Debouncer` and stored the delay as `self.delay`, while the
scheduling method was also named `delay`:

```lua
return setmetatable({ func = func, delay = 100 }, Debouncer)  -- field
function Debouncer:delay() ... end                            -- method
d:delay()  --> attempt to call method 'delay' (a number value)
```

Lua resolves the instance field before the metatable, so every call site failed.
This is the *same class of bug* as the original D-22 (debouncer methods
uncallable) reached from the opposite direction — which is exactly why the test
asserting `d:delay()` exists.

*D-51 — `bufnr = 0` keyed literally.* Throughout the Neovim API, `0` means "the
current buffer". `state_manager` used the argument directly as a table key, so
`register_buffer(0)` and `register_buffer(1)` created two entries for the same
buffer, and `get_suggestions(0)` returned `{}` while suggestions existed under
handle `1`. Found while hand-verifying the end-to-end flow.

**Expected Behavior:**
`d:delay()` schedules; `bufnr = 0` resolves to the current buffer everywhere.

**Current Behavior (pre-fix):**
6 debounce tests failed with "attempt to call method 'delay' (a number value)";
state lookups with `0` silently missed.

**Reproduction Steps:**
```
D-50: local d = Debouncer.create(function() end, 10); d:delay()
D-51: state.register_buffer(0, "lua"); state.get_buffer_state(vim.api.nvim_get_current_buf()) --> {}
```

**Environment:**
- Neovim: 0.12.0 (any)

---

## Impact Assessment

**Severity:** High (D-50 blocks all debounced analysis) / Medium (D-51 silent
wrong-bucket writes)

**Affected Users:**
- [x] All users (D-50)
- [x] API consumers passing `bufnr = 0` (D-51)

**Business Impact:**
- [x] Operational efficiency — both would have shipped silently without tests

---

## Proposed Solution

**Solution Description:**
Rename the colliding field; normalise buffer handles at the state-manager
boundary.

**Technical Approach:**
- D-50: rename the instance field to `delay_ms`, with a comment explaining the
  shadowing hazard so it is not "cleaned up" back to `delay` later.
- D-51: add a local `resolve(bufnr)` in `state_manager` that maps `nil`/`0` to
  `nvim_get_current_buf()`, applied in `register_buffer`, `get_buffer_state` and
  `cleanup_buffer` (and therefore transitively in `set_suggestions` /
  `get_suggestions`).

**Alternative Solutions Considered:**
- [x] D-50: use a separate internal table for fields: rejected, more indirection
      than the problem warrants.
- [x] D-51: document "do not pass 0": rejected — contradicts every other Neovim
      API and would be a permanent footgun.

---

## Acceptance Criteria

**Definition of Done:**
- [x] Code written and tested
- [x] Tests passing
- [x] Documentation updated (`docs/api.md` notes `bufnr = 0` handling)

**Acceptance Criteria:**
- [x] `d:delay()`, `d:call()`, `d:cancel()`, `d:dispose()` are all callable
- [x] No instance field shares a name with a Debouncer method
- [x] `get_suggestions(0)` and `get_suggestions(<current handle>)` agree
- [x] `cleanup_buffer(0)` clears the current buffer's state

---

## Testing Plan

**Test Cases:**
- [x] `debounce_spec`: "returns an instance whose methods are callable"
- [x] `debounce_spec`: 7 further cases (coalescing, cancel, dispose, immediate
      call, throwing callback, idle remaining time)
- [x] `state_spec`: "treats bufnr 0 as the current buffer"

**Test Data:** n/a.

---

## Rollback Plan

n/a — both fixes are local and covered by tests.

---

## Related Issues/PRDs

- [x] PRD: `./../prd/002-repository-remediation.md` (D-50, D-51)
- [x] Related: ISS-004 (same remediation pass)

---

## Notes

Worth recording as evidence for the PRD's "vacuous tests" risk (§11): both
defects were invisible to inspection and caught only because the specs assert
*behaviour* (`d:delay()` actually schedules) rather than *shape* (the method
exists). D-51 was found by hand-verification, which argues for keeping the
manual end-to-end check in the workflow alongside the suite.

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
| 2025-01-01 | Jeff | Raised during remediation; both defects resolved same day |
