# Issue: JS workspace cannot install, test, lint or build

**Issue ID:** ISS-008
**Status:** Open
**Priority:** P0
**Type:** Bug
**Created:** 2025-01-01
**Author:** Jeff
**Assignee:** [Unassigned]
**Labels:** bug, blocker, js-workspace, toolchain

---

## Summary

Every documented command for the root JavaScript workspace fails in a clean
checkout. Covers **D-01 … D-05**. Blocked on the OQ-1 decision in ISS-011.

---

## Problem Description

**What is the problem?**

| Command | Result |
|---------|--------|
| `npm test` | `sh: jest: command not found` (nothing installed, no lockfile) |
| `npm run build` | `webpack` is in the script but not in `devDependencies` |
| `npm run lint` | `eslint: command not found` |

Beyond the missing installs:
- **D-02:** `src/index.js` mixes ESM (`import { Components } from './components'`)
  with CJS (`require.main === module`), and there is no Babel config and no
  `"type": "module"`. Jest cannot parse the file.
- **D-03:** it imports `./components` and `./utils` — neither directory has an
  `index.js`; the files are `Components.js` and `helpers.js`.
- **D-04:** `jest.config.js` never registers `tests/setup.js` (no
  `setupFilesAfterEach`), so the setup file is dead code.
- **D-05:** `tests/setup.js` calls `console.log.mockRestore()` on a bare
  `jest.fn()` — if the setup were ever wired up, every test would throw.

**Expected Behavior:**
`npm ci && npm run lint && npm test && npm run build` exits 0 from a clean clone.

**Current Behavior:**
All four commands fail.

**Reproduction Steps:**
```
1. git clone <repo> && cd jeff_pair_programmer
2. npm test          -> jest: command not found
3. npm install && npm test  -> parse error on src/index.js (ESM/CJS mix)
4. npm run build     -> webpack not found
```

**Environment:**
- Node.js: 18+ (not declared in `engines`)
- npm: 9+
- OS: any

---

## Impact Assessment

**Severity:** Critical

**Affected Users:**
- [x] All contributors
- [x] CI (treated as a first-class consumer of the command surface)

**Business Impact:**
- [x] Operational efficiency — no verification is possible
- [x] Customer experience — the README's quick-start is false

---

## Proposed Solution

**Solution Description:**
Pick one module system, make the imports resolve, wire up Jest properly, and
commit a lockfile.

**Technical Approach:**
- **AD-1 decision needed:** CJS everywhere (simplest Jest path, recommended) vs
  ESM via `"type": "module"` + `--experimental-vm-modules`. No file may mix both.
- Add `src/components/index.js` and `src/utils/index.js`, or rewrite the imports
  to concrete paths.
- Register `tests/setup.js` in `jest.config.js` via `setupFilesAfterEach`.
- Rewrite the setup to `jest.spyOn(console, 'log').mockImplementation(() => {})`
  so `mockRestore()` is valid.
- Either add `webpack` + `webpack.config.js`, or drop the `build` script. The
  README's script table must match `package.json` exactly.
- Commit `package-lock.json`; declare `engines.node` and add `.nvmrc`.

**Alternative Solutions Considered:**
- [ ] Delete the JS workspace entirely: viable if OQ-1 concludes it has no
      purpose — see ISS-011. That would close this ticket as "won't fix".

---

## Acceptance Criteria

**Definition of Done:**
- [ ] Code written and tested
- [ ] Code reviewed
- [ ] Tests passing
- [ ] Documentation updated
- [ ] Version deployed

**Acceptance Criteria:**
- [ ] `npm ci && npm run lint && npm test && npm run build` exits 0 in a clean clone
- [ ] `package-lock.json` committed
- [ ] No file mixes ESM and CJS
- [ ] Every import resolves
- [ ] `tests/setup.js` is registered and does not throw
- [ ] README script table matches `package.json` exactly
- [ ] `engines.node` declared and `.nvmrc` present

---

## Testing Plan

**Test Cases:**
- [ ] Clean-clone verification in CI (`npm ci`, not `npm install`)
- [ ] Jest resolves and parses every file under `src/`
- [ ] Setup file executes its before/after hooks without error

**Test Data:** n/a.

---

## Rollback Plan

Changes are additive (deps, config, index files); revert the commit if the
toolchain regresses.

---

## Related Issues/PRDs

- [x] PRD: `./../prd/002-repository-remediation.md` (D-01 … D-05, FR-001)
- [x] Depends on: ISS-011 (OQ-1 — what is `src/` for?)
- [x] Related: ISS-009 (test quality), ISS-010 (CI)

---

## Notes

Phase 1 of the PRD timeline (~1 day). Deliberately **not** started during the
plugin remediation: the user prioritised `neovim-pair-agent`, and answering OQ-1
first avoids fixing a toolchain for code that may be deleted.

---

## Timeline

| Milestone | Due Date | Status |
|-----------|----------|--------|
| Analysis | 2025-01-01 | Done |
| Implementation | — | Blocked on ISS-011 |
| Testing | — | Pending |
| Deployment | — | Pending |

---

## Change History

| Date | Author | Change |
|------|--------|--------|
| 2025-01-01 | Jeff | Initial issue, raised from the PRD-002 audit |
