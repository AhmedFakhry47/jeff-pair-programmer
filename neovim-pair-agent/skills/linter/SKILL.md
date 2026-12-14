---
name: linter
description: Summarise the diagnostics already published for a buffer, grouped by severity and source. Use when triaging what is currently wrong with a file.
---

# Linter Skill

Reports what LSP servers, pair.nvim and any other diagnostic producer have
published for a buffer. It does **not** shell out to external linters, so it is
instant and dependency-free.

Implementation: [`lua/pair/skills/linter.lua`](../../lua/pair/skills/linter.lua)

## Usage

```vim
:PairSkill linter
```

```lua
require("pair.skills").execute("linter", { bufnr = 0 })
```

## Arguments

| Argument | Type | Default | Description |
|----------|------|---------|-------------|
| `bufnr` | integer | current buffer | Buffer to summarise |

## Returns

```lua
{
  ok = true,
  skill = "linter",
  bufnr = 1,
  issues = {
    { lnum = 2, severity = "warning", source = "pair", message = "...", code = "R001" },
    { lnum = 5, severity = "error",   source = "pair", message = "...", code = "R005" },
  },
  summary = {
    total = 2,
    by_severity = { warning = 1, error = 1 },
    by_source = { pair = 2 },
  },
}
```

`lnum` is 1-indexed (Neovim diagnostics are 0-indexed internally). Issues are
sorted by line. An invalid buffer returns `{ ok = false, error = "invalid buffer: ..." }`.
