---
name: code-gen
description: Generate boilerplate snippets from language templates. Use when scaffolding a function or test stub in Lua, Python or JavaScript.
---

# Code Gen Skill

Template-based snippet generation. Deterministic — there is no AI backend.

Implementation: [`lua/pair/skills/code_gen.lua`](../../lua/pair/skills/code_gen.lua)

## Usage

```vim
:PairSkill code-gen
```

```lua
require("pair.skills").execute("code-gen", {
  language = "lua",     -- lua | python | javascript (defaults to &filetype)
  template = "function",-- function | test
  name = "handle_input",
  owner = "jeff",       -- used in the generated TODO marker
})
```

## Arguments

| Argument | Type | Default | Description |
|----------|------|---------|-------------|
| `language` | string | `vim.bo.filetype` | Template language |
| `template` | string | `"function"` | `function` or `test` |
| `name` | string | `"new_thing"` | Identifier to generate |
| `owner` | string | `"todo"` | Owner embedded in the TODO marker |

## Returns

```lua
{
  ok = true,
  skill = "code-gen",
  language = "lua",
  template = "function",
  code = "local function handle_input()\n  -- TODO(jeff): implement\nend",
  lines = { "local function handle_input()", "  -- TODO(jeff): implement", "end" },
}
```

On an unsupported language or template:

```lua
{ ok = false, error = "no templates for language 'cobol' (have: javascript, lua, python)" }
```

`require("pair.skills").execute()` never throws — errors are always returned.

## Supported templates

| Language | `function` | `test` |
|----------|-----------|--------|
| lua | `local function %s()` | `T["%s"] = function()` |
| python | `def %s():` | `def test_%s():` |
| javascript | `function %s() {}` | `test('%s', () => {})` |
