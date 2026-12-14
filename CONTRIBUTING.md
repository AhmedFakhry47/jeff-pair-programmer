# Contributing

## What's in this repository

| Path | What it is | State |
|------|------------|-------|
| `neovim-pair-agent/` | Lua Neovim plugin — the working product | ✅ tested, runs |
| `docs/` | PRDs, issues, architecture, API | ✅ reconciled with reality |
| `src/`, `tests/`, `config/`, `scripts/` | JavaScript scaffolding | ❌ does not run — see [ISS-008](./docs/issues/008-js-workspace-toolchain-broken.md), [ISS-011](./docs/issues/011-decide-fate-of-src-workspace.md) |

Start at the **[issue index](./docs/issues/README.md)**.

## Requirements

- **Neovim 0.9+** (0.12 recommended) — required for the plugin
- **Node 18+** — only for the JS workspace, which is currently broken
- Optional: `luacheck`, `stylua` (the Makefile skips them when absent)

```bash
brew install neovim stylua
brew install luarocks && luarocks install luacheck
```

## Working on the plugin

```bash
cd neovim-pair-agent

make test     # 88 assertions inside a real Neovim (nvim --headless -l)
make smoke    # loads as a user would; fails on ANY error output
make lint     # luacheck
make format   # stylua --check
make check    # all of the above
```

`make check` must pass before you open a PR.

### Testing rules

Tests run **inside Neovim**, so they get the genuine `vim.*` API — there is no
mock to keep in sync (decision AD-3).

- **No assertion-free tests.** A test that would still pass if you replaced the
  implementation with a no-op is worse than no test. This is a named risk in
  [PRD 002 §11](./docs/prd/002-repository-remediation.md#11-risks--mitigations);
  the JS suite already fell into it ([ISS-009](./docs/issues/009-vacuous-test-and-this-binding.md)).
- **Assert behaviour, not shape.** `expect.truthy(type(d.delay) == "function")`
  would have passed while `d:delay()` was broken (D-50). Call the thing.
- Add the spec to the list in `tests/run.lua`.

### Code conventions

From [PRD 002 §10](./docs/prd/002-repository-remediation.md#10-technical-considerations):

- **AD-2 — call convention.** Core modules are dot-called with an explicit module
  table. **Never use `self` in a function defined with `.`** — that single
  mistake accounted for defects D-23 … D-27. Only lifecycle objects (Debouncer)
  use metatables and colon-calls.
- **No silent stubs.** A public function is either implemented or absent. Do not
  add `return {}` placeholders — that was the repository's original failure mode
  ([ISS-006](./docs/issues/006-packaging-and-stub-code.md)).
- **Never write into the user's buffer.** UI renders into its own scratch buffer
  from `nvim_create_buf(false, true)`. A regression test enforces this
  ([ISS-005](./docs/issues/005-ui-panel-corrupts-user-buffer.md)).
- **Never map bare motions globally.** `j`, `k`, `[`, `]` and friends are
  buffer-local to the panel. A regression test asserts `maparg("j", "n") == ""`.
- **Feature-detect every optional API.** Use `vim.uv or vim.loop`,
  `vim.islist or vim.tbl_islist`, `vim.lsp.get_clients or vim.lsp.get_active_clients`.
  Check the function exists before calling it — several defects were calls to
  functions that never existed in any Neovim version (D-24, D-25, D-30, D-34, D-35).
- **Guard user callbacks with `pcall`** and notify once per session, never once
  per keystroke.

### Adding an analysis rule

1. Add a pure function to `lua/pair/core/rules.lua`. No `vim.*` calls — rules
   take a context and return suggestions.
2. Register it in `rules.all` with the next `Rxxx` id.
3. Add cases to `lua/tests/rules_spec.lua`, including a **false-positive guard**
   (e.g. R005 must not flag the identifier `retrieval` as `eval`).
4. Document it in the rule tables in `README.md` and `docs/configuration.md`.

## Documentation

**Documentation describes only what exists.** If a feature is planned, label it
"Planned" explicitly — do not write it in the present tense. Dead links to
documents that were never written are a tracked defect class (D-42).

Every command shown in a README should be executed by CI (PRD metric M5).

## Issues and PRDs

- Use [`docs/issues/issue-template.md`](./docs/issues/issue-template.md) and
  [`docs/prd/prd-template.md`](./docs/prd/prd-template.md).
- One ticket per coherent unit of work, not one per defect line.
- A ticket is only `Resolved` when a **named automated test** asserts the fix.
  List the test case names under *Testing Plan*.
- Reference the PRD defect id (`D-xx`) where one exists.

## Commits and branches

- `main` — release branch
- `first-release` — current integration branch
- Conventional-ish subjects: `fix(plugin): ...`, `test(plugin): ...`,
  `docs(prd): ...`, `chore(ci): ...`
- Explain **why** in the body, and reference the ticket (`ISS-00x`) and defect
  ids (`D-xx`).

## Pull requests

1. `make check` passes in `neovim-pair-agent/`
2. New behaviour has a non-vacuous test
3. Docs updated in the same PR
4. The relevant ticket's acceptance criteria are ticked, or you explain why not
