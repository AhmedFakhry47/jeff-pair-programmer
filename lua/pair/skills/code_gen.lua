-- code-gen skill: template-based snippet generation.
--
-- No AI backend in this phase; this emits deterministic scaffolding so the
-- skill contract is exercisable end to end.

local M = {}

M.name = "code-gen"
M.description = "Generate boilerplate snippets from templates"

local TEMPLATES = {
  lua = {
    ["function"] = "local function %s()\n  -- TODO(%s): implement\nend",
    test = 'T["%s"] = function()\n  -- arrange / act / assert\nend',
  },
  python = {
    ["function"] = 'def %s():\n    """TODO(%s): implement."""',
    test = "def test_%s():\n    assert False, 'not implemented'",
  },
  javascript = {
    ["function"] = "function %s() {\n  // TODO(%s): implement\n}",
    test = "test('%s', () => {\n  expect(true).toBe(false);\n});",
  },
}

---@return string[] supported languages
function M.languages()
  local out = vim.tbl_keys(TEMPLATES)
  table.sort(out)
  return out
end

---@param args table {template?: string, name?: string, language?: string, owner?: string}
---@return table
function M.execute(args)
  local language = args.language or vim.bo.filetype
  local template = args.template or "function"
  local name = args.name or "new_thing"
  local owner = args.owner or "todo"

  local set = TEMPLATES[language]
  if not set then
    return {
      ok = false,
      error = string.format(
        "no templates for language '%s' (have: %s)",
        tostring(language),
        table.concat(M.languages(), ", ")
      ),
    }
  end

  local body = set[template]
  if not body then
    return { ok = false, error = string.format("unknown template '%s' for %s", template, language) }
  end

  local code = string.format(body, name, owner)

  return {
    skill = M.name,
    language = language,
    template = template,
    code = code,
    lines = vim.split(code, "\n", { plain = true }),
  }
end

return M
