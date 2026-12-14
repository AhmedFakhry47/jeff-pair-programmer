# Issue: `require("pair")` fails before executing any feature code

**Issue ID:** ISS-002
**Status:** Resolved
**Priority:** P0
**Type:** Bug
**Created:** 2025-01-01
**Author:** Jeff
**Assignee:** Jeff
**Labels:** bug, blocker, neovim-pair-agent, load-time

---

## Summary

The plugin could not be loaded at all. `require("pair")` raised a module-not-found
error on its first four lines, so no feature code ever ran. Covers defects
**D-10, D-11, D-12, D-13**.

---

## Problem Description

**What is the problem?**
`lua/pair/init.lua:7-11` required `pair.core`, `pair.integrations`, `pair.ui`,
`pair.config` and `pair.skills`. None of `core/`, `integrations/`, `ui/` or
`config/` contained an `init.lua`, so the very first `require` failed. Three more
load-time faults sat behind it.

**Expected Behavior:**
`require("pair").setup({})` returns the module and starts the agent.

**Current Behavior:**
```
E5108: Error executing lua .../lua/pair/init.lua:7: module 'pair.core' not found
```

**Reproduction Steps:**
```
1. nvim --clean --cmd "set rtp+=/path/to/neovim-pair-agent"
2. :lua require("pair").setup({})
3. Observe: module 'pair.core' not found
```

**Environment:**
- Neovim: any (0.9 - 0.12)
- OS: any

---

## Impact Assessment

**Severity:** Critical

**Affected Users:**
- [x] All users — the plugin is 100% non-functional

**Business Impact:**
- [x] Customer experience — the documented install instructions cannot work
- [x] Operational efficiency — every downstream defect was masked by this one

---

## Proposed Solution

**Solution Description:**
Create the missing aggregator modules and make submodule loading lazy so that
loading the entry point is cheap and cannot fail.

**Technical Approach:**
- Add `core/init.lua`, `ui/init.lua`, `integrations/init.lua`, `config/init.lua`.
- Expose submodules through a `__index` metamethod that `require`s on first use.
- D-11: implement `config.setup(opts)` and keep `set_default` as an alias.
- D-12: `agent.lua` required `pair.core.debounce`; the file is at
  `pair/debounce.lua` — standardise on one module path.
- D-13: `skills/init.lua` required three empty directories and called
  `register()` before `_registered` existed — initialise the registry at module
  scope and add real skill modules.

**Alternative Solutions Considered:**
- [x] Flatten everything into one file: rejected, loses testability.
- [x] Eager-require all submodules: rejected, makes startup cost proportional to
      module count and reintroduces load-order fragility.

---

## Acceptance Criteria

**Definition of Done:**
- [x] Code written and tested
- [x] Tests passing
- [x] Documentation updated

**Acceptance Criteria:**
- [x] Every `require(...)` under `lua/pair/**` resolves
- [x] `require("pair").setup({})` exits 0 headless with **empty stderr**
- [x] `setup()` is idempotent (no duplicate augroups on a second call)
- [x] `config.set_default` alias still works for older configs
- [x] Skills registry loads regardless of require order

---

## Testing Plan

**Test Cases:**
- [x] `make smoke` — loads as a user would, fails on any error output
- [x] `integration_spec`: "loads and starts without error"
- [x] `integration_spec`: "is idempotent - no duplicate augroups"
- [x] `config_spec`: "supports the historical set_default() alias"
- [x] `integration_spec`: "registers the three built-in skills"

**Test Data:** n/a — load-time behaviour.

---

## Rollback Plan

`git revert` the remediation commit. The previous state is non-functional, so
there is no regression risk in rolling forward.

---

## Related Issues/PRDs

- [x] PRD: `./../prd/002-repository-remediation.md` (D-10 … D-13)
- [x] Blocks: ISS-003, ISS-004, ISS-005 (all masked by this defect)

---

## Notes

This defect hid every other runtime bug in the plugin: because nothing loaded,
nothing else could be observed. Fixing it first was what made ISS-003 → ISS-005
discoverable.

---

## Timeline

| Milestone | Due Date | Status |
|-----------|----------|--------|
| Analysis | 2025-01-01 | Done |
| Implementation | 2025-01-01 | Done |
| Testing | 2025-01-01 | Done |
| Deployment | — | Pending (repo has no commits yet) |

---

## Change History

| Date | Author | Change |
|------|--------|--------|
| 2025-01-01 | Jeff | Initial issue, raised from the PRD-002 audit |
| 2025-01-01 | Jeff | Resolved — verified by `make test` + `make smoke` |
