-- Rules provider (ISS-014).
--
-- Wraps the existing rule engine in the provider contract. Synchronous: it
-- invokes its callback immediately, which is what keeps `analyze()` able to
-- return a value for callers that do not pass a callback.

local config = require("pair.config")
local rules = require("pair.core.rules")
local structural = require("pair.core.structural_rules")

local M = {}

M.name = "rules"
M.synchronous = true

---The rule engine scans whole lines, so very large buffers are declined here
---rather than in the agent - window-based providers can still serve them.
---@param context table
---@return boolean
function M.supports(context)
  local max_lines = config.get().analysis.max_lines
  return (context.buffer.line_count or 0) <= max_lines
end

---@param context table
---@param callback fun(err: string|nil, suggestions: table[])
function M.generate(context, callback)
  local cfg = config.get()
  local out = {}

  -- Line rules plus, when enabled, the graph-derived structural rules.
  local all = vim.deepcopy(rules.all)
  if cfg.structural.enabled then
    for _, rule in ipairs(structural.all) do
      table.insert(all, rule)
    end
  end

  for _, rule in ipairs(all) do
    if not cfg._disabled_rules[rule.id] then
      local ok, result = pcall(rule.run, context)
      if ok then
        for _, suggestion in ipairs(result or {}) do
          suggestion.provider = M.name
          table.insert(out, suggestion)
        end
      else
        -- One broken rule must not lose the others' findings.
        vim.schedule(function()
          vim.notify(string.format("pair.nvim: rule %s failed: %s", rule.id, tostring(result)), vim.log.levels.WARN)
        end)
      end
    end
  end

  callback(nil, out)
end

---Nothing to cancel: the rule engine is pure CPU and returns immediately.
function M.cancel() end

return M
