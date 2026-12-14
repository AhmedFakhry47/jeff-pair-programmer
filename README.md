# Jeff's Pair Programmer

Monorepo for pair-programming tooling.

> **This repository tracks source code only.** Product requirement documents,
> issue tickets and agent tooling are kept locally and excluded via
> `.gitignore` (`docs/`, `.pi/`, `neovim-pair-agent/docs/`,
> `neovim-pair-agent/skills/`).

## Contents

| Path | What it is | State |
|------|------------|-------|
| [`neovim-pair-agent/`](./neovim-pair-agent) | Pair-programming side panel for Neovim (Lua) | ✅ working, 88 tests |
| `src/`, `tests/` | JavaScript workspace | ❌ does not build or test |

### neovim-pair-agent

A Neovim plugin that analyses the buffer you are editing and surfaces ranked
suggestions in a floating panel plus `vim.diagnostic` entries. Local rule-based
analysis — no AI backend, no network transport.

```lua
require("pair").setup({})
```

```bash
cd neovim-pair-agent
make test     # 88 assertions, inside a real Neovim
make smoke    # loads as a user would; fails on ANY error output
make check    # lint + format + test + smoke
```

Requires Neovim 0.9+ (tested on 0.12). See
[`neovim-pair-agent/README.md`](./neovim-pair-agent/README.md).

### JavaScript workspace

**Known broken — do not rely on the scripts below.** In a clean clone:

| Command | Result |
|---------|--------|
| `npm test` | fails — nothing installed, no lockfile committed |
| `npm run build` | fails — `webpack` is in the script but not in `devDependencies` |
| `npm run lint` | fails — eslint not installed |

`src/index.js` also mixes ESM `import` with `require.main` and imports
directories that have no `index.js`. Whether this workspace should be repaired
or deleted is an open decision; it has no consumer and shares no code with the
Neovim plugin.

## Repository layout

```
neovim-pair-agent/     Neovim plugin (Lua) - the working product
  lua/pair/            plugin source
  lua/tests/           specs + harness
  plugin/pair.lua      user commands
  tests/run.lua        test entry point
  Makefile             test / smoke / lint / format / check
src/                   JavaScript workspace (broken)
tests/                 Jest setup
.github/workflows/     CI (Neovim 0.9.5 / 0.10.4 / stable / nightly)
```

## Contributing

See [CONTRIBUTING.md](./CONTRIBUTING.md) for conventions — in particular the
Lua call convention, the ban on assertion-free tests, and the rules about never
writing into a user's buffer or remapping bare motions.

## Branches

- `main` — release
- `first-release` — current integration branch

## License

MIT — see [LICENSE](./LICENSE).
