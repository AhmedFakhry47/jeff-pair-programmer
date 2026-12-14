# Product Requirement Document: Repository Remediation — "Make It Work"

**Title:** Jeff's Pair Programmer — Remediation to a Working, Verifiable Baseline
**Version:** 0.2.0
**Status:** In Review — Phases 2-5 complete for `neovim-pair-agent`
**Created:** 2025-01-01
**Last Updated:** 2025-01-01
**Author:** Jeff (drafted with Pi)
**Reviewers:** [Pending]

---

## 1. Executive Summary

The `jeff_pair_programmer` repository currently contains two aspirational products — a JavaScript
"workspace" (`src/`, `tests/`) and a Neovim plugin, `neovim-pair-agent` (`lua/pair/**`) — plus a rich
documentation set. **Neither product currently runs.** The JS app cannot be tested or built, the Lua
plugin fails on `require("pair")` before executing a single line of feature code, and the repository
has zero git commits.

This PRD defines the work required to take the repository from "scaffolding that describes software"
to "software that demonstrably works", with automated verification (tests + CI) as the definition of
done. It is a **remediation PRD**: no new product surface is added beyond what PRD-001 and the
existing implementation manifests already promised.

## 2. Problem Statement

**What problem are we solving?**
- `npm test`, `npm run lint`, and `npm run build` all fail in a clean checkout (missing/incorrect
  dependencies, ESM/Jest mismatch, `webpack` not installed).
- `require("pair")` in Neovim errors immediately: `pair/core`, `pair/ui`, `pair/integrations`, and
  `pair/skills` sub-module entry points referenced by `lua/pair/init.lua:7-11` do not exist.
- Large parts of the Lua code are non-executable: static functions call `self.*`, list merging uses
  `table.concat`, and several `vim.*` APIs invoked do not exist in any Neovim version.
- The documentation (README, PRD-001, `neovim-pair-agent/docs/*`) describes capabilities that have no
  corresponding working implementation, which erodes trust in the docs as a source of truth.
- There is no CI, no lockfile, no test coverage, and no commit history — so nothing prevents the
  repository from regressing back into this state.

**Why is this important now?**
- The repository is the showcase artifact for the pair-programming workflow it advocates; a broken
  showcase undermines the workflow.
- Every additional feature built on the current base inherits the same load-time failures.
- Fixing load-order and API-compatibility defects is 10x cheaper before more modules depend on them.

## 3. Goals & Objectives

### Primary Goal
A clean clone of this repository can be set up and verified in under 10 minutes with a single
documented command sequence, where **every documented command exits 0** and both products run.

### Success Metrics
- [ ] M1: `npm ci && npm run lint && npm test && npm run build` exits 0 from a clean clone.
- [ ] M2: `require("pair").setup({})` loads in Neovim ≥ 0.9 with **zero** errors or deprecation warnings.
- [ ] M3: Lua test suite (busted/plenary) runs in CI with ≥ 70% coverage of `lua/pair/core/**`.
- [ ] M4: JS test suite reports ≥ 80% statement coverage of `src/**`, with zero vacuous (assertion-free) tests.
- [ ] M5: 100% of commands shown in `README.md` and `neovim-pair-agent/docs/getting-started.md` are
      executed by CI (doc-command parity).
- [ ] M6: Repository has a meaningful commit history (initial commit + one commit per remediation phase).

### KPIs
- [ ] KPI 1: Clean-clone setup time (target < 10 min)
- [ ] KPI 2: CI pass rate on `main` (target 100%)
- [ ] KPI 3: Count of known-broken public functions (target 0)
- [ ] KPI 4: Documentation drift — documented features with no test (target 0)

## 4. Target Audience

**Primary Users:**
- Jeff (project owner / primary developer)
- Neovim users installing `neovim-pair-agent` via a plugin manager
- Contributors cloning the repo to add a skill or UI component

**Secondary Users:**
- Reviewers evaluating the pair-programming workflow
- CI/automation (treated as a first-class consumer of the command surface)

## 5. Scope

### In Scope
- [ ] Repairing the JS workspace toolchain (deps, module system, Jest config, setup file, lint).
- [ ] Repairing `neovim-pair-agent` so it loads, attaches, and renders at least one real suggestion.
- [ ] Replacing non-existent/deprecated `vim.*` API calls with supported equivalents.
- [ ] Correcting the Lua module layout so every `require` resolves.
- [ ] Removing or implementing dead/placeholder code (no silent no-ops in the public API).
- [ ] Minimal but real test suites for both products (JS: Jest; Lua: busted or plenary.nvim).
- [ ] CI workflow running lint + tests for both products.
- [ ] Reconciling documentation with actual behaviour; marking unimplemented features as "Planned".
- [ ] Consolidating the duplicated implementation manifests under `.pi/agent/skills/neovim-pair-agent/`.

### Out of Scope
- [ ] Any real LLM/AI inference backend (suggestions remain rule-based and local in this phase).
- [ ] Telescope/Mason/Treesitter deep integrations beyond a feature-detected optional path.
- [ ] Publishing to npm or a plugin registry.
- [ ] The React component library hinted at by `src/components/` and `src/hooks/` (decide: keep as a
      plain Node utility library, or delete — see OQ-1).
- [ ] Telemetry transport implementation (remains disabled and inert).

## 5.1 Progress

`neovim-pair-agent` has been remediated and now runs. Verified locally on Neovim
0.12.0:

| Check | Command | Result |
|-------|---------|--------|
| Loads clean | `make smoke` | ✅ zero error output, agent running, `:checkhealth pair` passes |
| Test suite | `make test` | ✅ 88 assertions, 0 failures |
| Syntax | `loadfile` over all 30 Lua files | ✅ 0 errors |
| End to end | analyse a real `.js` file | ✅ 4 suggestions + 4 diagnostics + rendered panel |

All defects D-10 … D-38 are closed (see §6.2/§6.3). Remaining open work: the JS
workspace (D-01 … D-08), git history and CI verification on the matrix
(D-40 … D-43 are partially done — the workflow exists but has never run).

## 6. Defect Inventory (authoritative source for the work)

### 6.1 JavaScript workspace — blocking
| ID | File:Line | Defect | Effect |
|----|-----------|--------|--------|
| D-01 | `package.json` | `webpack` referenced by `build` but not a dependency; no lockfile | `npm run build` fails |
| D-02 | `src/index.js:6,9` | ESM `import` with no Babel/`"type":"module"`, mixed with `require.main` | Module cannot be parsed by Jest or Node |
| D-03 | `src/index.js:6,9` | Imports `./components` and `./utils` — no `index.js` in either directory | Unresolved module |
| D-04 | `jest.config.js` | `tests/setup.js` never registered (`setupFilesAfterEach` absent) | Setup is dead code |
| D-05 | `tests/setup.js:13` | `console.log.mockRestore()` on a bare `jest.fn()` | Throws if setup is ever wired up |
| D-06 | `src/utils/helpers.test.js:20-22` | Assertion inside `setTimeout` without `done`/fake timers | Test passes vacuously; debounce is untested |
| D-07 | `src/utils/helpers.js:17-22` | `func.apply(this, args)` inside an arrow function | `this` is module scope, not call site |
| D-08 | repo root | Empty `config/`, `scripts/`, `data/`, `src/hooks/`, `test_helpers/` | Structure promised by README is hollow |

### 6.2 neovim-pair-agent — blocking (load-time) — ✅ CLOSED
| ID | File:Line | Defect | Effect | Fix |
|----|-----------|--------|--------|-----|
| D-10 | `lua/pair/init.lua:7-11` | `require`s `pair.core`, `pair.integrations`, `pair.ui`, `pair.config` — none have `init.lua` | `require("pair")` errors immediately | ✅ aggregators added; submodules now lazy-required via `__index` |
| D-11 | `lua/pair/init.lua:15` | Calls `pair.config.set_default()` — never defined | Error even if D-10 fixed | ✅ `config.setup()` with `set_default` alias |
| D-12 | `lua/pair/core/agent.lua:116` | `require("pair.core.debounce")` but file lives at `lua/pair/debounce.lua` | Attach fails | ✅ single `pair.debounce` module |
| D-13 | `lua/pair/skills/init.lua:13-15,86-88` | `require`s empty `skills/code-*` dirs; `Skills.register` runs before `_registered` exists | Index-nil error at load | ✅ registry initialised at module scope; real skill modules added |

### 6.3 neovim-pair-agent — logic / API correctness — ✅ CLOSED
| ID | Defect | Fix |
|----|--------|-----|
| D-20 | Supported filetypes listed as bare identifiers (`javascript,` …) → all `nil` | ✅ string literals in `config.filetypes` + O(1) lookup set |
| D-21 | Global normal-mode maps on `j`, `k`, `[`, `]` | ✅ panel-local maps only; global maps are `<leader>`-prefixed. Regression test asserts `maparg("j")  == ""` |
| D-22 | Debouncer objects are plain tables with no metatable; methods use `self` | ✅ metatable-based instances. Tests also caught a *new* shadowing bug (field `delay` hid method `delay`) → renamed `delay_ms` |
| D-23 | Static (`.`) functions reference `self` | ✅ all modules dot-call with explicit module table |
| D-24 | `vim.treesitter.get_local_treesitter_buffer` does not exist | ✅ `vim.treesitter.get_parser` behind `pcall` + feature detection |
| D-25 | `vim.fn.getbuflinebufn` does not exist | ✅ `nvim_buf_line_count` / `getfsize` |
| D-26 | `isdirectory()` used to test for files; unbounded upward walk | ✅ `vim.fs.find(markers, { upward = true })`, returns `nil` when not found |
| D-27 | `table.concat` used to merge lists; undefined global `config`; `self` | ✅ real pipeline: collect → filter → dedupe → rank → truncate → format |
| D-28 | `nvim_open_win` on buffer `0` (user's buffer), float `width` | ✅ own scratch buffer, integer geometry, lazy creation, `enter = false`. Test asserts the source buffer is byte-identical after analysis |
| D-29 | `nvim_buf_set_lines` called with a **window** id | ✅ buffer handles throughout; extmark highlighting |
| D-30 | `vim.fn.uuid()` does not exist | ✅ `uv.hrtime()` + randomness |
| D-31 | `os.time() - os.clock()` mixes epoch and CPU clock | ✅ single monotonic source; test asserts non-negative + monotonic |
| D-32 | `update_preferences` assigns a value to itself | ✅ actually persists; `get_preference` added |
| D-33 | Autocmd event `LspAttached` | ✅ `LspAttach` / `LspDetach` |
| D-34 | `client.diagnostic_set(...)` does not exist | ✅ `vim.diagnostic.set` in a dedicated namespace |
| D-35 | `vim.lsp.get_active_clients` deprecated; `vim.lsp.notify` does not exist | ✅ `get_clients` with 0.9 fallback; `client:notify` with both call forms |
| D-36 | `require("pair").attach(buf)` not exported | ✅ `attach`/`detach`/`on_attach` are public and tested |
| D-37 | npm manifest for a Lua plugin with fake deps and a recursive `install` script | ✅ `package.json` deleted; replaced with `Makefile`, `.luacheckrc`, `stylua.toml` |
| D-38 | Empty `lua/tests/`, `skills/code-gen/`, `skills/linter/` | ✅ 88-assertion suite; `code_gen.lua`/`linter.lua` + `SKILL.md` for each |

**New defects found by the tests** (would have shipped silently):
| ID | Defect | Fix |
|----|--------|-----|
| D-50 | Debouncer instance field `delay` shadowed the `delay()` method under `__index = Debouncer` | Renamed the field to `delay_ms` |
| D-51 | `state_manager` keyed state on a literal `0` when callers passed `bufnr = 0` ("current buffer" in every Neovim API) | Added `resolve()` normalisation + test |

### 6.4 Repository / process
| ID | Location | Defect |
|----|----------|--------|
| D-40 | repo root | Zero git commits on `main`; no lockfile; `.DS_Store` tracked-adjacent |
| D-41 | `.pi/agent/skills/neovim-pair-agent/` | Two near-duplicate manifests, one with a typo (`NEVIM_…`); all steps `"success": false` |
| D-42 | `docs/prd/001`, `README.md`, `neovim-pair-agent/docs/*` | Link to non-existent files (`architecture.md`, `api-spec.md`, `implementation-plan.md`); describe unimplemented behaviour |
| D-43 | repo root | No CI workflow, no `engines`/`.nvmrc`, no CONTRIBUTING |

## 7. Functional Requirements

### FR-001: Working JavaScript workspace
- **Description:** A clean clone can install, lint, test, and build the JS workspace.
- **Acceptance Criteria:**
  - [ ] A single module system is chosen and applied consistently (recommend ESM via
        `"type": "module"` + `--experimental-vm-modules`, or CJS everywhere). No file mixes both.
  - [ ] `src/components/index.js` and `src/utils/index.js` exist, or imports are rewritten to
        concrete paths (fixes D-03).
  - [ ] `npm ci && npm run lint && npm test && npm run build` exits 0; `package-lock.json` committed.
  - [ ] `build` either installs its bundler or is removed/replaced with a no-op-free alternative;
        the README script table matches `package.json` exactly.
  - [ ] `jest.config.js` registers `tests/setup.js`; setup uses `jest.spyOn(console, 'log')` so
        `mockRestore()` is valid (D-04, D-05).

### FR-002: Correct, tested utility library
- **Description:** `helpers` behaves as documented and is covered by non-vacuous tests.
- **Acceptance Criteria:**
  - [ ] `debounce` and `throttle` preserve the caller's `this` and arguments (D-07).
  - [ ] Timing behaviour is tested with `jest.useFakeTimers()`, asserting both "only last call wins"
        and "leading-call suppression" (D-06).
  - [ ] `checkEnvironment` returns a value (`'browser' | 'node'`) rather than only logging, so it is
        assertable.
  - [ ] Coverage of `src/utils/**` ≥ 90% statements.

### FR-003: Plugin loads cleanly
- **Description:** `require("pair").setup({})` succeeds on a stock Neovim ≥ 0.9.
- **Acceptance Criteria:**
  - [ ] Every `require(...)` in `lua/pair/**` resolves (D-10, D-12, D-13); sub-module `init.lua`
        aggregators exist or `init.lua` requires concrete modules.
  - [ ] `config` exposes a real `setup`/`set_default(opts)` that deep-merges over
        `config/default.lua` and validates types (D-11).
  - [ ] `pair.setup({})` is idempotent (second call does not duplicate autocmds or windows).
  - [ ] A headless smoke test (`nvim --headless -c "lua require('pair').setup({})" -c "qa!"`) exits 0
        with empty stderr, and runs in CI.

### FR-004: Safe activation and keymaps
- **Description:** The agent activates only for configured filetypes and never breaks core editing.
- **Acceptance Criteria:**
  - [ ] Supported filetypes are string literals sourced from config (D-20), overridable via `setup`.
  - [ ] No global mapping of `j`, `k`, `[`, `]`. Suggestion navigation is buffer-local to the
        suggestion window, or under a configurable `<leader>`-prefixed prefix (D-21).
  - [ ] All autocmds live in a single named augroup with `clear = true`.
  - [ ] Disabling via `setup({ enabled = false })` registers no autocmds and creates no windows.

### FR-005: Reliable debouncing
- **Description:** One debouncer implementation, correct under rapid input.
- **Acceptance Criteria:**
  - [ ] The duplicate debouncer in `agent.lua:222-250` is deleted; `lua/pair/debounce.lua` is the
        single source (D-22).
  - [ ] `Debouncer.create` returns an object whose metatable exposes `delay`, `call`, `cancel`,
        `is_pending`, `get_remaining`; `d:delay()` works.
  - [ ] Debouncers are per-buffer, not a single `Agent._debounce` shared across buffers.
  - [ ] Unit tests cover: coalescing N rapid calls into 1, cancel-before-fire, and cleanup on
        `BufDelete`.

### FR-006: Context builder that returns real data
- **Description:** Context capture works on supported Neovim versions without errors.
- **Acceptance Criteria:**
  - [ ] No `self` in dot-called functions (D-23); module uses a consistent call convention.
  - [ ] Treesitter access uses `vim.treesitter.get_parser` guarded by `pcall` and feature detection;
        absence of a parser degrades gracefully to `nil` (D-24).
  - [ ] File stats use real APIs (`vim.api.nvim_buf_line_count`, `vim.fn.getfsize`) (D-25).
  - [ ] `find_project_root` uses `vim.fs.find`/`vim.fs.root` with a marker list and a depth bound;
        returns `nil` when no marker is found (D-26).
  - [ ] Capture latency < 50 ms p95 on a 2,000-line buffer, asserted by a benchmark test.

### FR-007: Recommendation generator producing at least one real rule
- **Description:** Generation returns a ranked, deduplicated list of suggestions.
- **Acceptance Criteria:**
  - [ ] List merging uses `vim.list_extend` (not `table.concat`); `config` is required, not global (D-27).
  - [ ] At least three working rules ship (e.g. `console.log` left in source, TODO without owner,
        function length > N), each with `confidence`, `severity`, `reason`.
  - [ ] Confidence filtering, ranking by `config.suggestions.priority`, dedup, and `max_count`
        truncation are each unit-tested.
  - [ ] Analyzers with no implementation are removed, not left as `return {}` stubs.

### FR-008: UI that never corrupts the user's buffer
- **Description:** Suggestions render in a dedicated scratch float.
- **Acceptance Criteria:**
  - [ ] Windows are created over a scratch buffer from `nvim_create_buf(false, true)`; never buffer
        `0` (D-28).
  - [ ] `nvim_buf_set_lines` is called with buffer handles; all `width`/`height` values are integers
        via `math.floor` (D-29).
  - [ ] Windows are created lazily on first suggestion and closed on `VimLeavePre`/`BufDelete`; no
        window is opened during `setup`.
  - [ ] Content is truncated to window width; no wrapping artifacts; `q`/`<Esc>` closes (buffer-local).
  - [ ] Telescope is optional and feature-detected; its absence does not error.

### FR-009: Honest state management
- **Acceptance Criteria:**
  - [ ] Session id generated without `vim.fn.uuid` (e.g. `vim.loop.hrtime()` + randomness) (D-30).
  - [ ] Durations computed from a single monotonic source (D-31).
  - [ ] `update_preferences(key, value)` actually persists; no self-assignments (D-32).
  - [ ] `StateManager.initialize()` is invoked by `setup`; `get_state()` never returns `nil`.
  - [ ] Buffer entries are removed on `BufDelete` (no unbounded growth).

### FR-010: LSP integration on supported APIs
- **Acceptance Criteria:**
  - [ ] Autocmd uses `LspAttach`/`LspDetach` (D-33).
  - [ ] Diagnostics are published via `vim.diagnostic.set` with a dedicated namespace — no
        `client.diagnostic_set` (D-34).
  - [ ] `vim.lsp.get_clients` used with a `vim.fn.has('nvim-0.10')` fallback; no `vim.lsp.notify` (D-35).
  - [ ] `pair.attach(bufnr)` / `pair.detach(bufnr)` are exported and documented (D-36).
  - [ ] Merge logic prefers LSP diagnostics and suppresses overlapping pair suggestions, with tests
        for the overlap predicate.

### FR-011: Skills subsystem that loads
- **Acceptance Criteria:**
  - [ ] `code-review`, `code-gen`, and `linter` exist as real Lua modules with an `execute(args)`
        contract, or are removed from the registry (D-13, D-38).
  - [ ] Registration does not depend on load order; `_registered` is initialized at module scope.
  - [ ] `Skills.execute` on an unknown skill returns a structured error, and that path is tested.
  - [ ] `skills/*/SKILL.md` exists for every registered skill.

### FR-012: Distribution metadata
- **Acceptance Criteria:**
  - [ ] `neovim-pair-agent/package.json` is removed or reduced to tooling-only; fake deps deleted;
        no self-recursive `install` script (D-37).
  - [ ] Install instructions for lazy.nvim/packer are present and verified in a container/headless run.
  - [ ] Minimum Neovim version is declared and enforced at `setup` with a clear error message.

### FR-013: CI and repository hygiene
- **Acceptance Criteria:**
  - [ ] `.github/workflows/ci.yml` runs: JS lint+test+build, Lua lint (`luacheck`), Lua tests, and
        the headless smoke test — on push and PR.
  - [ ] Initial commit exists; history is non-empty with one commit per phase (D-40).
  - [ ] `.gitignore` covers `node_modules/`, `coverage/`, `.DS_Store`.
  - [ ] Manifests consolidated to one file with accurate `success` flags (D-41).
  - [ ] Dead doc links removed or the target documents created (D-42).
  - [ ] `engines.node` / `.nvmrc` and a `CONTRIBUTING.md` exist (D-43).

## 8. Non-Functional Requirements

### Performance
- [ ] Context capture: < 50 ms p95 on a 2,000-line buffer.
- [ ] Suggestion render: < 16 ms (one frame) after generation completes.
- [ ] No blocking work on the UI thread during `TextChanged`; all analysis behind the debouncer.
- [ ] Startup cost of `require("pair")` < 10 ms (lazy-require heavy submodules).

### Security & Privacy
- [ ] Telemetry remains disabled by default and performs no network I/O until explicitly opted in.
- [ ] No buffer contents leave the machine in this phase; asserted by a test that fails if any
      HTTP/socket API is referenced outside `telemetry.lua`.
- [ ] No `eval`-style execution of suggestion payloads; suggestions apply only via explicit user action.

### Reliability
- [ ] Any error inside an autocmd callback is caught (`pcall`) and surfaced via `vim.notify` once per
      session — never a traceback storm on every keystroke.
- [ ] `:checkhealth pair` reports configuration, Neovim version, and optional-dependency status.
- [ ] Plugin degrades to a documented reduced mode when Treesitter/LSP/Telescope are absent.

### Maintainability
- [ ] `luacheck` and `eslint` pass with zero warnings; both run in CI.
- [ ] Consistent Lua call convention per module (documented in `docs/architecture/README.md`).
- [ ] Every public function is either implemented or absent — no silent no-op stubs.

## 9. User Stories

| Priority | Story | Acceptance Criteria |
|----------|-------|---------------------|
| P0 | As a developer cloning the repo, I want `npm test` to actually run tests, so I can trust the suite | FR-001, FR-002 |
| P0 | As a Neovim user, I want `require("pair").setup({})` to load without errors | FR-003 |
| P0 | As a Neovim user, I want the plugin to never remap `j`/`k` or write into my buffer | FR-004, FR-008 |
| P1 | As a developer, I want at least one real suggestion to appear while I type | FR-006, FR-007 |
| P1 | As a contributor, I want CI to tell me if I broke either product | FR-013 |
| P1 | As a user, I want `:checkhealth pair` to explain why a feature is unavailable | NFR-Reliability |
| P2 | As a maintainer, I want the docs to describe only what exists | FR-013 / D-42 |
| P2 | As a user, I want to add a custom skill without editing core files | FR-011 |

## 10. Technical Considerations

### Architecture decisions required
- **AD-1 — JS module system:** ESM (`"type": "module"`) vs CJS. Recommendation: CJS for the Node
  utility library (simplest Jest path), revisit if a browser bundle is ever needed.
- **AD-2 — Lua call convention:** All core modules use dot-call with explicit module table (no `self`),
  except objects with lifecycle (Debouncer) which use metatables and colon-call.
- **AD-3 — Lua test runner:** `plenary.nvim` busted harness (runs inside Neovim, gives real `vim.*`)
  over standalone `busted` + a hand-written `vim` mock.
- **AD-4 — Suggestion engine:** rule-based and synchronous in this phase; the `Agent` ↔ generator
  boundary must stay async-ready (callback or coroutine) so an LLM backend can slot in later.

### Dependencies
- [ ] Node ≥ 18, npm ≥ 9 (declare in `engines`).
- [ ] Neovim ≥ 0.9 (0.10 path for `vim.lsp.get_clients`).
- [ ] Dev: `jest`, `eslint`, `luacheck`, `stylua`, `plenary.nvim`.
- [ ] Optional at runtime: `nvim-treesitter`, `telescope.nvim` — feature-detected, never required.

### Integrations
- [ ] Neovim LSP via `vim.diagnostic` namespaces.
- [ ] GitHub Actions for CI.
- [ ] Pi agent skills (`.pi/agent/skills/**`) as the orchestration layer for the remediation itself.

## 11. Risks & Mitigations

| Risk | Probability | Impact | Mitigation |
|------|-------------|--------|------------|
| Scope creep into "build the AI features" | High | High | This PRD is explicitly remediation-only; AI backend deferred to PRD-003 |
| Hidden breakage behind load-time errors (more bugs appear once modules load) | High | Medium | Fix in dependency order (FR-003 first), add tests per module as it starts loading |
| Neovim API churn across 0.9/0.10/0.11 | Medium | Medium | Feature-detect; CI matrix over stable + nightly |
| Two products in one repo diverge again | Medium | Medium | Single CI workflow gates both; doc-command parity check (M5) |
| Rewriting is cheaper than repairing for some modules | Medium | Low | Allow per-module rewrite where defect count > 5 (e.g. `rendering_engine.lua`, `recommendation_generator.lua`) |
| "Fixed" code still unverified because tests are vacuous | Medium | High | Coverage gates + a lint rule/review check banning assertion-free tests |

## 12. Timeline

### Phases
- **Phase 0 — Baseline (0.5 day):** Initial git commit; CI skeleton that runs and *fails loudly*;
  pin Node/Neovim versions. Freezes the current state as a reference point.
- **Phase 1 — JS workspace green (1 day):** FR-001, FR-002. (D-01…D-08)
- **Phase 2 — Plugin loads (1 day):** FR-003, FR-004, FR-005 + headless smoke test. (D-10…D-13, D-20…D-22)
- **Phase 3 — Core correctness (2 days):** FR-006, FR-007, FR-009. (D-23…D-27, D-30…D-32)
- **Phase 4 — UI & LSP (2 days):** FR-008, FR-010. (D-28, D-29, D-33…D-36)
- **Phase 5 — Skills & packaging (1 day):** FR-011, FR-012. (D-37, D-38)
- **Phase 6 — Hygiene & docs (1 day):** FR-013; doc reconciliation; manifest consolidation. (D-40…D-43)

### Milestones
- [ ] MS-1: Repository has history and a red CI pipeline [end Phase 0]
- [ ] MS-2: `npm ci && npm run lint && npm test && npm run build` green [end Phase 1]
- [x] MS-3: `require('pair').setup({})` green headless (`make smoke`, zero error output) [Phase 2]
- [x] MS-4: First real suggestion rendered end-to-end (4 findings on a sample `.js` file: R001/R002/R004/R005, panel + diagnostics) [Phase 4]
- [ ] MS-5: All gates green, docs match reality, PRD-002 marked Approved → Done [end Phase 6]

## 13. Open Questions

- **OQ-1:** Is the JS workspace meant to become a React component library (per `src/components/`,
  `src/hooks/`, README), or is it a Node utility library supporting the plugin? If neither, should it
  be deleted? *(Blocks FR-001 scope.)*
- **OQ-2:** Does `neovim-pair-agent` stay in this monorepo or split to its own repository?
- **OQ-3:** Which backend will eventually generate suggestions (local rules forever, Pi agent, or an
  external API)? Determines the async boundary in AD-4.
- **OQ-4:** Is Neovim 0.9 support required, or can we target 0.10+ and drop the compatibility shims?

## 14. Approval

| Role | Name | Signature | Date |
|------|------|-----------|------|
| Product Owner | Jeff | | |
| Engineering Lead | | | |
| QA Lead | | | |

---

## Revision History

| Version | Date | Author | Changes |
|---------|------|--------|---------|
| 0.1.0 | 2025-01-01 | Jeff | Initial draft — defect inventory from full repository audit |
| 0.2.0 | 2025-01-01 | Jeff | neovim-pair-agent remediated: D-10…D-38 closed, D-50/D-51 found by tests, 88 assertions green, docs reconciled |

---

## Related Documents

- [PRD 001: Pair Programming Workspace](./001-pair-programming-workspace.md)
- [PRD Template](./prd-template.md)
- [ISS-001: Implement Scaffolder Skill](../issues/001-need-scaffolder-skill.md)
- Implementation manifest: `.pi/agent/skills/neovim-pair-agent/IMPLEMENTATION_MANIFEST.json`
