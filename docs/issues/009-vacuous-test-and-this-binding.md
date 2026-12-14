# Issue: The only JS test asserts nothing; `debounce`/`throttle` lose `this`

**Issue ID:** ISS-009
**Status:** Open
**Priority:** P1
**Type:** Bug
**Created:** 2025-01-01
**Author:** Jeff
**Assignee:** [Unassigned]
**Labels:** bug, js-workspace, testing, test-quality

---

## Summary

`helpers.test.js` passes without asserting anything, and the `debounce`/`throttle`
helpers it claims to cover bind the wrong `this`. Covers **D-06, D-07**.

---

## Problem Description

**What is the problem?**

*D-06 — vacuous test.* The suite's only assertion lives inside a `setTimeout`
with no `done` callback and no fake timers:

```js
debounced(1); debounced(2); debounced(3);
setTimeout(() => {
  expect(calls).toEqual([3]);   // runs after the test has already passed
}, 150);
```

Jest finishes the synchronous body, reports a pass, and the assertion either
never runs or runs unattached. The test would pass even if `debounce` were
`() => {}`.

*D-07 — wrong `this`.* Both helpers call `func.apply(this, args)` from inside an
**arrow function**. Arrow functions capture `this` lexically, so `this` is the
module scope (`undefined` in strict mode / ESM), not the call site:

```js
debounce: (func, wait) => {
  let timeout;
  return (...args) => {
    timeout = setTimeout(() => func.apply(this, args), wait);  // module scope
  };
}
```

Any method debounced this way loses its receiver.

**Expected Behavior:**
Timing behaviour is asserted deterministically; the caller's `this` and arguments
are preserved.

**Current Behavior:**
A green suite that verifies nothing, over a helper that is subtly broken.

**Reproduction Steps:**
```
1. Replace the body of helpers.debounce with a no-op
2. npm test
3. Observe: still passes
```

**Environment:**
- Node.js: 18+
- Jest: 29

---

## Impact Assessment

**Severity:** High

**Affected Users:**
- [x] All contributors — a green suite that proves nothing is worse than no suite
- [x] Any consumer debouncing a method

**Business Impact:**
- [x] Operational efficiency — false confidence in CI

---

## Proposed Solution

**Solution Description:**
Rewrite the helpers to preserve the receiver, and the tests to use fake timers.

**Technical Approach:**
- Convert the returned wrappers to `function` expressions so `this` is dynamic,
  and forward with `func.apply(this, args)`.
- Rewrite tests with `jest.useFakeTimers()` + `jest.advanceTimersByTime()`,
  asserting:
  - only the last of N rapid calls executes,
  - arguments are forwarded,
  - `this` is preserved when a method is debounced,
  - `throttle` suppresses calls inside the window and allows one after it.
- Make `checkEnvironment()` **return** `'browser' | 'node'` instead of only
  logging, so it is assertable at all.
- Add a review rule banning assertion-free tests; target ≥ 90% statement
  coverage of `src/utils/**`.

**Alternative Solutions Considered:**
- [ ] Keep real timers with `done`: rejected — slow and flaky.
- [ ] Drop the helpers and depend on lodash: viable if OQ-1 (ISS-011) concludes
      the workspace is a thin utility layer; decide there first.

---

## Acceptance Criteria

**Definition of Done:**
- [ ] Code written and tested
- [ ] Code reviewed
- [ ] Tests passing
- [ ] Documentation updated

**Acceptance Criteria:**
- [ ] Mutating `debounce`'s body to a no-op makes the suite **fail**
- [ ] `debounce`/`throttle` preserve `this` and all arguments
- [ ] Timing is tested with fake timers, not wall-clock waits
- [ ] `checkEnvironment()` returns an assertable value
- [ ] `src/utils/**` statement coverage ≥ 90%
- [ ] Zero assertion-free tests in the suite

---

## Testing Plan

**Test Cases:**
- [ ] debounce: coalescing, argument forwarding, `this` preservation, cancel
- [ ] throttle: in-window suppression, post-window execution, `this` preservation
- [ ] checkEnvironment: node branch (and browser branch via a `window` stub)
- [ ] Mutation check: no-op the helper bodies and confirm failures

**Test Data:** n/a.

---

## Rollback Plan

Tests are additive; the helper change is small and covered.

---

## Related Issues/PRDs

- [x] PRD: `./../prd/002-repository-remediation.md` (D-06, D-07, FR-002)
- [x] Depends on: ISS-008 (the suite cannot run at all until the toolchain works)
- [x] Related: ISS-011 (OQ-1)

---

## Notes

Note the contrast with the plugin work: the Lua suite caught two real bugs
(ISS-007) precisely because it asserts behaviour. This ticket exists to hold the
JS side to the same standard — the PRD lists "fixed code still unverified because
tests are vacuous" as a named risk (§11).

---

## Timeline

| Milestone | Due Date | Status |
|-----------|----------|--------|
| Analysis | 2025-01-01 | Done |
| Implementation | — | Blocked on ISS-008 |
| Testing | — | Pending |
| Deployment | — | Pending |

---

## Change History

| Date | Author | Change |
|------|--------|--------|
| 2025-01-01 | Jeff | Initial issue, raised from the PRD-002 audit |
