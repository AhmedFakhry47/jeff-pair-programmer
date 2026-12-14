# Issue: Decide what `src/` is for (OQ-1)

**Issue ID:** ISS-011
**Status:** Open
**Priority:** P1
**Type:** Technical Debt
**Created:** 2025-01-01
**Author:** Jeff
**Assignee:** Jeff (decision required from Product Owner)
**Labels:** decision, technical-debt, js-workspace, blocks-others

---

## Summary

The root JavaScript workspace has no stated purpose. It is scaffolded as a React
component library, contains only two trivial utilities, and has no relationship
to `neovim-pair-agent` — the repository's actual product. A decision is needed
before any effort is spent fixing it. Covers **D-08** and PRD **OQ-1**.

---

## Problem Description

**What is the problem?**

The README describes `src/components/` as "Reusable UI components" and
`src/hooks/` as "Custom React hooks", yet:

- React is not a dependency.
- `src/components/Components.js` exports `{ Button: null, Header: null, Footer: null, Card: null }`.
- `src/hooks/` is **empty**.
- `src/utils/helpers.js` contains `checkEnvironment`, `debounce`, `throttle` —
  none of which are used anywhere in the repository.
- `config/`, `scripts/`, `data/`, `test_helpers/` are all **empty**.
- The real product, `neovim-pair-agent`, is Lua and shares no code with `src/`.

So the workspace is scaffolding for a product that was never specified. PRD-001
describes a "collaborative development environment" whose actual deliverables
turned out to be documentation templates, not a JS application.

**Expected Behavior:**
Either the workspace has a documented purpose and a consumer, or it does not
exist.

**Current Behavior:**
~100 lines of unused code plus five empty directories, carrying a broken
toolchain (ISS-008) and a vacuous test (ISS-009) behind it.

**Reproduction Steps:**
```
1. grep -r "from './utils'" --include=*.js .   -> only src/index.js (which is itself unused)
2. ls src/hooks config scripts data test_helpers -> all empty
3. grep -ri react package.json                 -> no React dependency
```

**Environment:** n/a (scope decision).

---

## Impact Assessment

**Severity:** Medium (blocks two P0/P1 tickets)

**Affected Users:**
- [x] All contributors — unclear scope makes every change a judgement call

**Business Impact:**
- [x] Operational efficiency — ISS-008 and ISS-009 are ~2 days of work that may
      be entirely unnecessary

---

## Proposed Solution

**Solution Description:**
Pick one of three options.

**Option A — Delete it (recommended).**
Remove `src/`, `tests/`, `jest.config.js`, `.eslintrc.json` and the empty
directories; strip the JS scripts from `package.json`; keep the repo as
"neovim-pair-agent + documentation workflow".
- *Pros:* closes ISS-008 and ISS-009 as won't-fix immediately; the repo then
  contains only working software.
- *Cons:* PRD-001's framing needs rewriting.

**Option B — Node utility library supporting the plugin.**
Keep `src/utils`, delete `components`/`hooks`, and give it a real consumer
(e.g. a Node-side helper or build script used by the plugin).
- *Pros:* keeps a JS surface for tooling.
- *Cons:* the plugin currently needs nothing from Node; risks staying unused.

**Option C — Actually build the React component library.**
Add React, implement the four placeholder components, add hooks.
- *Pros:* matches the README as written.
- *Cons:* no stated user need; unrelated to the Neovim product; the largest
  effort by far.

**Technical Approach:**
Decide, then update PRD-001 and the root README to match, then unblock ISS-008
with the chosen scope.

**Alternative Solutions Considered:**
- [ ] Leave it as-is: rejected — it is the main source of the repository's
      "documentation describes software that does not exist" problem.

---

## Acceptance Criteria

**Definition of Done:**
- [ ] Decision recorded in this ticket and in PRD-002 §13 (OQ-1)
- [ ] PRD-001 and root README updated to match the decision
- [ ] ISS-008 and ISS-009 re-scoped, or closed as won't-fix
- [ ] No empty directories left in the tree

**Acceptance Criteria:**
- [ ] A single sentence in the README states what `src/` is for — or `src/` is gone
- [ ] No directory in the repository is empty
- [ ] No README describes a capability with no implementation

---

## Testing Plan

**Test Cases:**
- [ ] `find . -type d -empty` returns nothing
- [ ] Doc-command parity: every command in the README is executed by CI

**Test Data:** n/a.

---

## Rollback Plan

If Option A is taken and the code is later wanted, recover it from the git
history created by ISS-010. **Make the initial commit before deleting anything.**

---

## Related Issues/PRDs

- [x] PRD: `./../prd/002-repository-remediation.md` (OQ-1, D-08)
- [x] PRD: `./../prd/001-pair-programming-workspace.md` (the framing being questioned)
- [x] Blocks: ISS-008, ISS-009
- [x] Depends on: ISS-010 (commit history, so deletion is recoverable)

---

## Notes

Raised because the plugin remediation made the asymmetry obvious: one half of
this repository is now tested, documented working software, and the other half is
scaffolding for an unspecified product. Recommendation is **Option A** — the
repository is far more credible as "a working Neovim plugin plus a documentation
workflow" than as a half-built component library.

---

## Timeline

| Milestone | Due Date | Status |
|-----------|----------|--------|
| Analysis | 2025-01-01 | Done |
| Decision | — | **Awaiting Product Owner** |
| Implementation | — | Blocked |
| Deployment | — | Blocked |

---

## Change History

| Date | Author | Change |
|------|--------|--------|
| 2025-01-01 | Jeff | Raised from PRD-002 OQ-1 after the plugin remediation |
