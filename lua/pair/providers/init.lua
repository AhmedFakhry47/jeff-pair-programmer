-- Provider registry (ISS-014).
--
-- A provider is a source of suggestions:
--   {
--     name        = "rules",
--     synchronous = true|false,
--     supports    = function(context) -> boolean,
--     generate    = function(context, callback) end,  -- callback(err, suggestions)
--     cancel      = function() end,
--   }

local config = require("pair.config")

local M = {}

M._registered = {}

---@param provider table
---@return boolean ok
---@return string|nil err
function M.register(provider)
  if type(provider) ~= "table" or type(provider.name) ~= "string" then
    return false, "provider must be a table with a string `name`"
  end
  for _, fn in ipairs({ "supports", "generate" }) do
    if type(provider[fn]) ~= "function" then
      return false, string.format("provider '%s' must implement %s()", provider.name, fn)
    end
  end
  provider.cancel = provider.cancel or function() end
  M._registered[provider.name] = provider
  return true, nil
end

---@param name string
function M.unregister(name)
  M._registered[name] = nil
end

---@param name string
---@return table|nil
function M.get(name)
  return M._registered[name]
end

---Built-in providers. Safe to call repeatedly.
function M.initialize()
  -- Stale completions must not survive a reconfiguration.
  require("pair.core.completion_cache").clear()
  M.register(require("pair.providers.rules"))
  M.register(require("pair.providers.local_llm"))
  return M._registered
end

---Providers named in `config.providers`, in configured order, skipping any
---that are unknown or do not support this context.
---@param context table
---@return table[]
function M.enabled_for(context)
  -- Lazily register the built-ins: `generate()` is reachable without
  -- `setup()` (tests, the eval harness, :PairSkill), and an empty registry
  -- would silently produce zero suggestions.
  if vim.tbl_isempty(M._registered) then
    M.initialize()
  end

  local out = {}
  for _, name in ipairs(config.get().providers or { "rules" }) do
    local provider = M._registered[name]
    if provider and provider.supports(context) then
      table.insert(out, provider)
    end
  end
  return out
end

---@return string[]
function M.list()
  local names = vim.tbl_keys(M._registered)
  table.sort(names)
  return names
end

return M
