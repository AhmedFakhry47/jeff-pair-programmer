# Jeff's Pair Programmer

A pair-programming side panel for Neovim.

> **This repository tracks working source code only.** Documentation, PRDs,
> issue tickets and agent tooling are kept locally and excluded via
> `.gitignore`. Code that did not work has been deleted rather than left in the
> tree — see [History](#history).

## [neovim-pair-agent](./neovim-pair-agent)

Analyses the buffer you are editing and surfaces ranked suggestions in a
floating panel plus `vim.diagnostic` entries. Analysis is local and rule-based:
**no AI backend, no network code anywhere.**

```lua
require("pair").setup({})
```

```bash
cd neovim-pair-agent
make test     # 89 assertions, inside a real Neovim
make smoke    # loads as a user would; fails on ANY error output
make check    # lint + format + test + smoke
```

Requires Neovim 0.9+ (tested on 0.12). No mandatory dependencies.
Full documentation: [`neovim-pair-agent/README.md`](./neovim-pair-agent/README.md).

## Layout

```
neovim-pair-agent/
  lua/pair/            plugin source
    config/            defaults + merge/validation
    core/              agent, context capture, rules, generator, state
    ui/                scratch-buffer float panel
    integrations/      LspAttach hooks, diagnostic suppression
    skills/            code_review, code_gen, linter
    health.lua         :checkhealth pair
  lua/tests/           7 spec files + harness
  plugin/pair.lua      user commands
  tests/run.lua        test entry point
  Makefile             test / smoke / lint / format / check
.github/workflows/     CI (Neovim 0.9.5 / 0.10.4 / stable / nightly)
```

## History

This repository previously contained a JavaScript workspace (`src/`, `tests/`,
`jest.config.js`, `.eslintrc.json`, `package.json`) scaffolded as a React
component library. It had no consumer, shared no code with the plugin, and none
of its commands worked — `npm test`, `npm run lint` and `npm run build` all
failed in a clean clone. It has been **deleted**; recover it from git history if
it is ever wanted.

The same pass removed plugin code that existed but was never wired to anything:
an entire telemetry subsystem with no call sites, three speculative LSP helpers,
an in-memory preferences API nothing read, and two config options that did
nothing. One option documented as on-by-default (`lsp.suppress_overlapping`) was
genuinely useful but inert — it was wired up and tested instead of removed.

## Contributing

See [CONTRIBUTING.md](./CONTRIBUTING.md).

## Branches

- `main` — release
- `first-release` — current integration branch

## License

MIT — see [LICENSE](./LICENSE).
