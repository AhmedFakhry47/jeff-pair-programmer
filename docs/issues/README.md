# Issue Index

All issues use [`issue-template.md`](./issue-template.md). Defect IDs (`D-xx`)
map back to the inventory in
[PRD 002 §6](../prd/002-repository-remediation.md#6-defect-inventory-authoritative-source-for-the-work).

## Open

| ID | Title | Priority | Type | Defects | Blocked by |
|----|-------|----------|------|---------|------------|
| [ISS-011](./011-decide-fate-of-src-workspace.md) | Decide what `src/` is for (OQ-1) | P1 | Technical Debt | D-08 | Product Owner decision |
| [ISS-010](./010-repo-hygiene-and-ci.md) | No git history, unverified CI, dead doc links | P1 | Technical Debt | D-40 … D-43 | — |
| [ISS-008](./008-js-workspace-toolchain-broken.md) | JS workspace cannot install, test, lint or build | P0 | Bug | D-01 … D-05 | ISS-011 |
| [ISS-009](./009-vacuous-test-and-this-binding.md) | Vacuous JS test; `debounce`/`throttle` lose `this` | P1 | Bug | D-06, D-07 | ISS-008 |
| [ISS-001](./001-need-scaffolder-skill.md) | Implement Scaffolder Skill for Pi | P1 | Feature | — | — |

**Suggested order:** ISS-010 (commit + CI, makes everything else verifiable and
recoverable) → ISS-011 (decide scope) → ISS-008 → ISS-009.

## Resolved — `neovim-pair-agent` remediation

Verified on Neovim 0.12.0: `make test` → 88 passed / 0 failed; `make smoke` →
loads with zero error output.

| ID | Title | Priority | Type | Defects |
|----|-------|----------|------|---------|
| [ISS-002](./002-plugin-fails-to-load.md) | `require("pair")` fails before any feature code runs | P0 | Bug | D-10 … D-13 |
| [ISS-003](./003-agent-never-activates-and-hijacks-motions.md) | Agent never activates; globally remaps `j`/`k`/`[`/`]` | P0 | Bug | D-20, D-21 |
| [ISS-004](./004-nonexistent-apis-and-self-misuse.md) | Non-existent Neovim APIs; `self` in dot-called functions | P0 | Bug | D-22 … D-27, D-30 … D-36 |
| [ISS-005](./005-ui-panel-corrupts-user-buffer.md) | Panel opens a window over the user's own buffer | P0 | Bug | D-28, D-29 |
| [ISS-006](./006-packaging-and-stub-code.md) | npm manifest for a Lua plugin; empty dirs; stub analyzers | P1 | Technical Debt | D-37, D-38 |
| [ISS-007](./007-defects-found-during-remediation.md) | Two defects found by the new test suite | P1 | Bug | D-50, D-51 |

## Caveats on the resolved set

- All "green" results come from **one machine** (Neovim 0.12.0, macOS). The
  0.9/0.10 compatibility shims written in ISS-004 are **unverified** until
  ISS-010 lands and CI runs the matrix.
- Nothing is committed yet — the repository still has zero commits (ISS-010).

## Conventions

- One ticket per coherent unit of work, not one per defect line.
- A ticket is only `Resolved` when a named, automated test asserts the fix.
- Resolved tickets list the exact test case names under **Testing Plan**.
