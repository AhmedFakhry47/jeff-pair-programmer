-- Skills registry.
--
-- The previous version called `Skills.register()` at load time *before*
-- `_registered` existed (nil index), and required three empty directories.
-- Skills now live in real modules and the registry is initialised at module
-- scope so load order cannot matter.

local M = {}

-- Initialised here, not in `initialize()`.
M._registered = {}

---@param name string
---@param module table must expose `execute(args)`
---@return boolean ok
---@return string|nil err
function M.register(name, module)
  if type(name) ~= "string" or name == "" then
    return false, "skill name must be a non-empty string"
  end
  if type(module) ~= "table" or type(module.execute) ~= "function" then
    return false, string.format("skill '%s' must be a table exposing execute()", name)
  end

  M._registered[name] = module
  return true, nil
end

---@param name string
function M.unregister(name)
  M._registered[name] = nil
end

---@return table<string, table>
function M.get_available()
  return M._registered
end

---@return string[]
function M.list()
  local names = vim.tbl_keys(M._registered)
  table.sort(names)
  return names
end

---Run a skill. Unknown skills return a structured error rather than throwing.
---@param name string
---@param args table|nil
---@return table result
function M.execute(name, args)
  local skill = M._registered[name]
  if not skill then
    return { ok = false, error = string.format("Skill not found: %s", tostring(name)) }
  end

  local ok, result = pcall(skill.execute, args or {})
  if not ok then
    return { ok = false, error = string.format("Skill '%s' failed: %s", name, tostring(result)) }
  end

  result = result or {}
  result.ok = result.ok ~= false
  return result
end

---Load the built-in skills. Safe to call repeatedly.
function M.initialize()
  for _, name in ipairs({ "code_review", "code_gen", "linter" }) do
    local ok, module = pcall(require, "pair.skills." .. name)
    if ok then
      M.register(module.name or name, module)
    else
      vim.schedule(function()
        vim.notify(
          string.format("pair.nvim: failed to load skill '%s': %s", name, tostring(module)),
          vim.log.levels.WARN
        )
      end)
    end
  end
  return M._registered
end

return M
