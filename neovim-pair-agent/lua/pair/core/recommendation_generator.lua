-- Recommendation Generator.
--
-- Runs the rule set over a context, then filters -> ranks -> dedupes ->
-- truncates -> formats. The previous version merged lists with
-- `table.concat` (which builds a *string*) and read an undefined global
-- `config`; both are fixed here.

local config = require("pair.config")
local rules = require("pair.core.rules")

local M = {}

-- Fallback for 0.9 where `vim.list_extend` exists but we also want plain-Lua use.
local function extend(dst, src)
  for _, item in ipairs(src or {}) do
    table.insert(dst, item)
  end
  return dst
end

---@param suggestions table[]
---@param threshold number
---@return table[]
function M.filter_by_confidence(suggestions, threshold)
  local out = {}
  for _, s in ipairs(suggestions) do
    if (s.confidence or 0) >= threshold then
      table.insert(out, s)
    end
  end
  return out
end

---Stable sort: priority (asc) then confidence (desc) then line number (asc).
---@param suggestions table[]
---@param priority table<string, number>
---@return table[]
function M.rank(suggestions, priority)
  priority = priority or {}
  local ranked = extend({}, suggestions)

  table.sort(ranked, function(a, b)
    local pa = priority[a.category] or 99
    local pb = priority[b.category] or 99
    if pa ~= pb then
      return pa < pb
    end
    local ca, cb = a.confidence or 0, b.confidence or 0
    if ca ~= cb then
      return ca > cb
    end
    return (a.lnum or 0) < (b.lnum or 0)
  end)

  return ranked
end

---Drop repeats of the same rule on the same line.
---@param suggestions table[]
---@return table[]
function M.deduplicate(suggestions)
  local out, seen = {}, {}
  for _, s in ipairs(suggestions) do
    local key = string.format("%s:%s:%s", s.rule or "?", s.lnum or 0, s.title or "")
    if not seen[key] then
      seen[key] = true
      table.insert(out, s)
    end
  end
  return out
end

---@param suggestions table[]
---@param max integer
---@return table[]
function M.truncate(suggestions, max)
  if #suggestions <= max then
    return suggestions
  end
  local out = {}
  for i = 1, max do
    out[i] = suggestions[i]
  end
  return out
end

---Normalise into the shape the UI and diagnostics layers consume.
---@param suggestions table[]
---@return table[]
function M.format(suggestions)
  local out = {}
  for i, s in ipairs(suggestions) do
    table.insert(out, {
      index = i,
      rule = s.rule or "R000",
      title = s.title or "Suggestion",
      category = s.category or "best_practices",
      severity = s.severity or "info",
      confidence = s.confidence or 0,
      lnum = s.lnum or 1,
      text = s.text or "",
      reason = s.reason or "",
      code = s.code,
    })
  end
  return out
end

---Run every enabled rule against the context.
---@param context table
---@return table[] raw suggestions
function M.collect(context)
  local cfg = config.get()
  local raw = {}

  for _, rule in ipairs(rules.all) do
    if not cfg._disabled_rules[rule.id] then
      local ok, result = pcall(rule.run, context)
      if ok then
        extend(raw, result)
      else
        vim.schedule(function()
          vim.notify(
            string.format("pair.nvim: rule %s failed: %s", rule.id, tostring(result)),
            vim.log.levels.WARN
          )
        end)
      end
    end
  end

  return raw
end

---Full pipeline.
---@param context table
---@return table[] suggestions ready for display
function M.generate(context)
  if not context or not context.buffer then
    return {}
  end

  local cfg = config.get()
  local suggestions = M.collect(context)

  suggestions = M.filter_by_confidence(suggestions, cfg.suggestions.minimum_confidence)
  suggestions = M.deduplicate(suggestions)
  suggestions = M.rank(suggestions, cfg.suggestions.priority)
  suggestions = M.truncate(suggestions, cfg.suggestions.max_count)

  return M.format(suggestions)
end

return M
