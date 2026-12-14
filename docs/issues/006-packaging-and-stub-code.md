# Issue: npm manifest for a Lua plugin, empty skill directories, stub-only analyzers

**Issue ID:** ISS-006
**Status:** Resolved
**Priority:** P1
**Type:** Technical Debt
**Created:** 2025-01-01
**Author:** Jeff
**Assignee:** Jeff
**Labels:** technical-debt, packaging, neovim-pair-agent

---

## Summary

`neovim-pair-agent` shipped an npm `package.json` with fabricated dependencies
and a self-recursive install script, three empty skill directories, and five
analyzer functions that returned `{}`. Covers **D-37, D-38**, and the stub
analyzers behind FR-007.

---

## Problem Description

**What is the problem?**

*D-37 — packaging:* a Lua Neovim plugin carried an npm manifest declaring
`mason`, `treesitter`, `lsp` and `telescope` as npm dependencies. None are npm
packages — they are Neovim plugins. It also contained:

```json
"install": "npm install",      // infinite recursion
"test": "luasnip test",        // not a command; luasnip is a snippet engine
"build": "lua build.lua"       // build.lua does not exist
```

`npm install` could not succeed.

*D-38 — empty directories:* `lua/tests/`, `skills/code-gen/` and
`skills/linter/` were empty, while `skills/init.lua` required all three.

*Stub analyzers:* `recommendation_generator` declared `analyze_syntax`,
`analyze_patterns`, `analyze_best_practices`, `analyze_performance` and
`analyze_security` — each with a comment and `return {}`. The product's entire
value proposition was five empty functions.

**Expected Behavior:**
Tooling appropriate to a Lua plugin, no fictional dependencies, and analyzers
that actually produce findings.

**Current Behavior:**
`npm install` fails; the registry references empty directories; analysis always
returns zero suggestions.

**Reproduction Steps:**
```
1. cd neovim-pair-agent && npm install   -> fails on unresolvable packages
2. ls skills/code-gen skills/linter      -> empty
3. Call generate() on any buffer         -> {} (five empty analyzers)
```

**Environment:**
- Node.js: any
- Neovim: any

---

## Impact Assessment

**Severity:** High

**Affected Users:**
- [x] All users — the plugin produces nothing
- [x] Contributors — the documented dev setup (`npm install`) cannot work

**Business Impact:**
- [x] Operational efficiency
- [x] Customer experience — documentation describes capabilities that do not exist

---

## Proposed Solution

**Solution Description:**
Delete the npm manifest, adopt Lua tooling, and replace the five stubs with
working rules.

**Technical Approach:**
- Delete `package.json`. Add `Makefile` (`test`, `smoke`, `lint`, `format`,
  `check`), `.luacheckrc`, `stylua.toml`.
- `make lint` / `make format` degrade to a notice when luacheck/stylua are not
  installed, so the suite never hard-fails on a missing optional tool.
- Replace the stubs with `core/rules.lua`: five real rules (R001 debug
  statements, R002 unowned TODO, R003 long functions, R004 loose equality,
  R005 dynamic eval), each a pure function of the context with no `vim.*` calls
  so they are trivially testable.
- Implement `skills/code_gen.lua` and `skills/linter.lua`, and add a `SKILL.md`
  to each previously empty skill directory.
- Populate `lua/tests/` with the harness and 7 spec files.
- Rule of thumb adopted: **no silent no-op stubs in a public API** — a function
  is either implemented or absent.

**Alternative Solutions Considered:**
- [x] Keep a minimal `package.json` for tooling only: rejected — it implies the
      plugin is installable via npm, which it is not.
- [x] Use busted + a hand-written `vim` mock: rejected (AD-3) — running inside
      `nvim --headless -l` gives the real API with zero dependencies.

---

## Acceptance Criteria

**Definition of Done:**
- [x] Code written and tested
- [x] Tests passing
- [x] Documentation updated

**Acceptance Criteria:**
- [x] No npm manifest in the plugin
- [x] No fabricated dependencies anywhere
- [x] No empty directories (`find . -type d -empty` is clean)
- [x] At least three working rules, each with confidence/severity/reason
- [x] Every registered skill has a real module **and** a `SKILL.md`
- [x] `make test` runs with no external dependency installed
- [x] No public function returns a placeholder `{}`

---

## Testing Plan

**Test Cases:**
- [x] `rules_spec`: 16 cases across all five rules, incl. comment-exclusion and
      the "`retrieval` must not match `eval`" false-positive guard
- [x] `generator_spec`: "runs end to end over a real buffer" asserts R001, R002,
      R004 and R005 all fire on one file
- [x] `integration_spec`: code-gen / code-review / linter skill cases
- [x] `find . -type d -empty` returns nothing
- [x] `make test` passes on a machine with neither luacheck nor stylua

**Test Data:** per-language snippets; a 70-line Lua function for R003.

---

## Rollback Plan

Restoring `package.json` is possible from git history but pointless — it never
worked.

---

## Related Issues/PRDs

- [x] PRD: `./../prd/002-repository-remediation.md` (D-37, D-38, FR-007, FR-011, FR-012)
- [x] Related: ISS-010 (CI workflow that runs this tooling)

---

## Notes

The five empty analyzers are the clearest example of the repository's original
failure mode: structure that *describes* software rather than software. Rules now
live in a pure module precisely so that "is this implemented?" is answerable by a
unit test.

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
| 2025-01-01 | Jeff | Resolved — package.json deleted, 5 rules + 3 skills implemented |
