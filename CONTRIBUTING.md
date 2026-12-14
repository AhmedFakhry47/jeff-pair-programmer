# Contributing

## What's in this repository

| Path | What it is | State |
|------|------------|-------|
| `lua/`, `plugin/` | Neovim plugin sources (at the repo root, as Neovim requires) | ✅ tested, runs |
| `lua/tests/`, `tests/` | Spec files + the test entry point | ✅ 89 assertions |

The JavaScript workspace that used to sit alongside it was deleted: it had no
consumer and none of its commands worked (ISS-011, Option A). Recover it from
git history if ever needed.

> **Docs are not in this repository.** PRDs, issue tickets and agent tooling
> live in `docs/` and `.pi/`, which are gitignored — this repo tracks source
> code only. Ticket ids (`ISS-00x`) and defect ids (`D-xx`) below refer to that
> local set; ask the maintainer for a copy if you need it.

## Requirements

- **Neovim 0.10+** (0.12 recommended)
- Optional: `luacheck`, `stylua` (the Makefile skips them when absent)

```bash
brew install neovim stylua luajit luarocks
# luacheck MUST be installed against Lua 5.1/LuaJIT - the Lua 5.5 build fails
# to load at runtime.
luarocks --lua-dir=/opt/homebrew/opt/luajit --lua-version=5.1 install luacheck
export PATH="$HOME/.luarocks/bin:$PATH"
```

`make lint` and `make format` skip with a notice when the tools are missing
locally, but **fail hard when `CI` is set**. Skipping silently is how five
consecutive red CI runs went unnoticed while `make check` looked green.

No Node, no npm, no package manager of any kind.

## Working on the plugin

```bash
cd jeff-pair-programmer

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
  implementation with a no-op is worse than no test. The JS suite already fell
  into this (ISS-009): its only assertion sat inside a `setTimeout` with no
  `done`, so it passed vacuously.
- **Assert behaviour, not shape.** `expect.truthy(type(d.delay) == "function")`
  would have passed while `d:delay()` was broken (D-50). Call the thing.
- Add the spec to the list in `tests/run.lua`.

### Code conventions

- **AD-2 — call convention.** Core modules are dot-called with an explicit module
  table. **Never use `self` in a function defined with `.`** — that single
  mistake accounted for defects D-23 … D-27. Only lifecycle objects (Debouncer)
  use metatables and colon-calls.
- **No silent stubs, and no unwired code.** A public function is either
  implemented *and called* or absent. This covers three failure modes already
  found here: analyzers that returned `{}` (ISS-006), an entire telemetry module
  with zero call sites, and a config option (`lsp.suppress_overlapping`)
  documented as on-by-default that nothing ever read. If you add an option, add
  the code path that reads it and a test that proves it changes behaviour.
- **Never write into the user's buffer.** UI renders into its own scratch buffer
  from `nvim_create_buf(false, true)`. A regression test enforces this
  (ISS-005: the original code opened a float over buffer `0`).
- **Never map bare motions globally.** `j`, `k`, `[`, `]` and friends are
  buffer-local to the panel. A regression test asserts `maparg("j", "n") == ""`.
- **`bufnr = 0` means the current buffer.** Never compare or index it
  literally. This has now caused two separate bugs: state keyed under `0`
  instead of the real handle, and a cursor lookup that failed its window check
  and silently returned line 1 col 0 - inverting the completion prompt. Resolve
  it at every public entry point.
- **Know the version floor.** The minimum is **Neovim 0.10**, enforced in
  `lua/pair/init.lua` and by the CI matrix. `vim.system`, `vim.fs.joinpath`,
  `vim.uv` and `vim.list_slice` are all 0.10+ and are used unguarded. Do not
  add compatibility shims for 0.9 — CI proved the suite cannot run there, and a
  false compatibility claim is worse than a stated floor.
- **Feature-detect genuinely optional APIs** (Treesitter parsers, Telescope,
  LSP servers). Several original defects were calls to functions that never
  existed in any version (D-24, D-25, D-30, D-34, D-35).
- **Guard user callbacks with `pcall`** and notify once per session, never once
  per keystroke.

### Adding an analysis rule

1. Add a pure function to `lua/pair/core/rules.lua`. No `vim.*` calls — rules
   take a context and return suggestions.
2. Register it in `rules.all` with the next `Rxxx` id.
3. Add cases to `lua/tests/rules_spec.lua`, including a **false-positive guard**
   (e.g. R005 must not flag the identifier `retrieval` as `eval`).
4. Document it in the rule table in `README.md`.

## Documentation

**Documentation describes only what exists.** If a feature is planned, label it
"Planned" explicitly — do not write it in the present tense. Dead links to
documents that were never written are a tracked defect class (D-42).

Every command shown in a README should be executed by CI.

Tracked docs are limited to `README.md` files, `CONTRIBUTING.md` and code
comments. Anything longer-form belongs in the gitignored `docs/` tree.

## Issues and PRDs

- Use the templates in the local `docs/` tree (`issue-template.md`,
  `prd-template.md`).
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

## Licensing of contributions

This project is licensed under **Apache License 2.0**.

Under section 5, any contribution you intentionally submit for inclusion is
licensed under those same terms, with no additional conditions, unless you
state otherwise explicitly. No separate CLA is required.

Two obligations are worth knowing because they bind anyone redistributing a
modified copy (section 4):

- modified files must carry prominent notices stating that you changed them;
- the `NOTICE` file must be preserved and its contents propagated.

Neither applies to ordinary pull requests against this repository.

## Pull requests

1. `make check` passes at the repository root
2. New behaviour has a non-vacuous test
3. Docs updated in the same PR
4. The relevant ticket's acceptance criteria are ticked, or you explain why not
