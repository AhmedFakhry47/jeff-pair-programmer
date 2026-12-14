# Issue: No git history, unverified CI, dead doc links, duplicate manifests

**Issue ID:** ISS-010
**Status:** In Progress
**Priority:** P1
**Type:** Technical Debt
**Created:** 2025-01-01
**Author:** Jeff
**Assignee:** Jeff
**Labels:** technical-debt, ci, documentation, process

---

## Summary

The repository has **zero commits**, so the CI workflow added during the plugin
remediation has never executed. Documentation links to files that do not exist,
and the implementation manifest is duplicated. Covers **D-40 … D-43**.

---

## Problem Description

**What is the problem?**

*D-40 — no history.*
```
$ git log --oneline
fatal: your current branch 'main' does not have any commits yet
```
Nothing is version-controlled, nothing can trigger CI, and there is no baseline
to revert to.

*D-41 — duplicate manifests.* `.pi/agent/skills/neovim-pair-agent/` contains both
`IMPLEMENTATION_MANIFEST.json` and `NEVIM_PAIR_AGENT_IMPLEMENTATION_MANIFEST.json`
(note the typo). Every step in both is `"success": false`, which is now also
factually wrong — the implementation is done.

> **Found while fixing this:** the typo'd copy was **not valid JSON** — an
> unescaped newline inside a heredoc string broke it at line 96, so any tool
> consuming it would have thrown. It has been deleted.

*D-42 — dead links.* `docs/prd/001` and the former plugin README referenced
`architecture.md`, `api-spec.md`, `implementation-plan.md`, `integration.md`,
`development.md`, `performance.md`, `troubleshooting.md` and `examples/` — none
exist. (The plugin's own docs were reconciled during remediation; the root
`docs/` set has not been.)

*D-43 — missing scaffolding.* No `engines`/`.nvmrc`, no `CONTRIBUTING.md`, and
`.DS_Store` is present in the tree.

**Expected Behavior:**
A commit history, CI that has actually run and passed, and documentation whose
links resolve.

**Current Behavior:**
No history; CI is unproven; several doc links 404.

**Reproduction Steps:**
```
1. git log                  -> fatal: no commits
2. Follow any link in docs/prd/001 under "Related Documents" -> missing file
3. ls .pi/agent/skills/neovim-pair-agent/ -> two near-identical manifests
```

**Environment:** n/a (repository-level).

---

## Impact Assessment

**Severity:** High

**Affected Users:**
- [x] All contributors
- [x] Reviewers evaluating the workflow

**Business Impact:**
- [x] Operational efficiency — no regression protection whatsoever
- [x] Customer experience — docs that link to nothing erode trust in all docs

---

## Proposed Solution

**Solution Description:**
Commit the baseline, let CI run, then reconcile docs and manifests.

**Technical Approach:**
- Make the initial commit, then one commit per remediation phase so history is
  meaningful.
- Push and confirm `.github/workflows/neovim-pair-agent.yml` passes on the
  matrix (0.9.5 / 0.10.4 / stable / nightly). **The 0.9/0.10 compatibility shims
  in the plugin are currently unverified** — this is the ticket that proves them.
- Add a second workflow for the JS workspace once ISS-008 lands.
- Consolidate to one manifest, delete the `NEVIM_` typo'd copy, and set
  `success: true` for completed steps.
- Remove or create every dead doc target; add a doc-command parity check so
  commands shown in READMEs are executed by CI (PRD metric M5).
- Add `.gitignore` entries for `node_modules/`, `coverage/`, `.DS_Store`;
  add `CONTRIBUTING.md`, `engines.node`, `.nvmrc`.

**Alternative Solutions Considered:**
- [ ] Squash everything into one commit: rejected — loses the per-phase narrative
      that makes the remediation reviewable.

---

## Acceptance Criteria

**Definition of Done:**
- [ ] Code written and tested
- [ ] Code reviewed
- [ ] Tests passing
- [ ] Documentation updated
- [ ] Version deployed

**Acceptance Criteria:**
- [x] `git log` shows an initial commit plus one commit per phase
- [ ] CI has run and passed on all four Neovim versions ← **the remaining blocker**
- [ ] `make test` + `make smoke` green on 0.9.5 and 0.10.4 (shim verification)
- [x] Exactly one implementation manifest, with accurate `success` flags
- [x] Zero dead links in `docs/**` and both READMEs
- [ ] Every command shown in a README is executed by CI
- [x] `.gitignore` covers `node_modules/`, `coverage/`, `.DS_Store` (already did)
- [x] `CONTRIBUTING.md`, `engines.node` and `.nvmrc` exist

## Progress (2025-01-01)

Done:
- Repository committed to branch `first-release` with one commit per phase
- Deleted the invalid duplicate manifest; consolidated to one valid file with
  accurate `success` flags, a `validation.commands` block and recorded gaps
- Removed every dead doc link: `docs/architecture/README.md` and
  `docs/api/README.md` rewritten to describe what exists (the latter had
  fictional REST/GraphQL endpoints); PRD-001's "Related Documents" corrected
- Added `CONTRIBUTING.md`, `.nvmrc`, `engines.node`/`engines.npm`

Remaining:
- Push and confirm the CI matrix passes (0.9.5 / 0.10.4 / stable / nightly)
- Doc-command parity check (PRD metric M5)
- JS workspace CI job — blocked on ISS-008

---

## Testing Plan

**Test Cases:**
- [ ] CI matrix passes (this is the test)
- [ ] Link checker over `docs/**` and `*.md`
- [ ] Fresh-clone run of every documented command

**Test Data:** n/a.

---

## Rollback Plan

n/a — committing cannot regress a repository with no commits.

---

## Related Issues/PRDs

- [x] PRD: `./../prd/002-repository-remediation.md` (D-40 … D-43, FR-013)
- [x] Related: ISS-008 (JS workspace CI job), ISS-004 (shims this ticket verifies)

---

## Notes

This is the highest-leverage open ticket: until it lands, every "green" claim in
ISS-002 … ISS-007 rests on a single developer's local machine (Neovim 0.12.0,
macOS). The plugin's 0.9/0.10 fallbacks are written but untested.

---

## Timeline

| Milestone | Due Date | Status |
|-----------|----------|--------|
| Analysis | 2025-01-01 | Done |
| Implementation | — | Pending |
| Testing | — | Pending |
| Deployment | — | Pending |

---

## Change History

| Date | Author | Change |
|------|--------|--------|
| 2025-01-01 | Jeff | Initial issue, raised from the PRD-002 audit |
| 2025-01-01 | Jeff | CI workflow added during plugin remediation; still unexecuted |
| 2025-01-01 | Jeff | Committed history, consolidated manifests, fixed dead links, added CONTRIBUTING/.nvmrc/engines. Found the typo'd manifest was invalid JSON. CI execution still pending |
