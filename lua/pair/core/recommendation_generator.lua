-- Recommendation Generator.
--
-- Runs the rule set over a context, then filters -> ranks -> dedupes ->
-- truncates -> formats. The previous version merged lists with
-- `table.concat` (which builds a *string*) and read an undefined global
-- `config`; both are fixed here.

local config = require("pair.config")
local providers = require("pair.providers")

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

  -- A completion is not competing with the findings for a slot: it is the
  -- only entry with an action attached, and the one the user is waiting for.
  -- Truncating a ranked list by score let six rule findings push it out
  -- entirely - which is exactly the failure the split layout was supposed to
  -- prevent, and did not, because the cut happens here rather than in the UI.
  local completions, findings = {}, {}
  for _, s in ipairs(suggestions) do
    if type(s) == "table" and s.category == "completion" then
      table.insert(completions, s)
    else
      table.insert(findings, s)
    end
  end

  if #completions == 0 then
    return vim.list_slice(suggestions, 1, max)
  end

  -- Keep the best completion, then fill the rest of the budget with findings
  -- in their existing rank order.
  local kept = { completions[1] }
  for _, s in ipairs(findings) do
    if #kept >= max then
      break
    end
    table.insert(kept, s)
  end

  -- Restore the original relative order so the panel does not jump around.
  local keep = {}
  for _, s in ipairs(kept) do
    keep[s] = true
  end
  local out = {}
  for _, s in ipairs(suggestions) do
    if keep[s] then
      table.insert(out, s)
    end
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
      -- Attribution must survive formatting: the panel shows which provider
      -- produced each suggestion, and a dropped field made it anonymous.
      provider = s.provider or "rules",
      model = s.model,
      fix = s.fix,
      continuation = s.continuation,
      changedtick = s.changedtick,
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

---Apply the ranking pipeline to raw suggestions.
---@param raw table[]
---@return table[]
function M.pipeline(raw)
  local cfg = config.get()
  local suggestions = M.filter_by_confidence(raw, cfg.suggestions.minimum_confidence)
  suggestions = M.deduplicate(suggestions)
  suggestions = M.rank(suggestions, cfg.suggestions.priority)
  suggestions = M.truncate(suggestions, cfg.suggestions.max_count)
  return M.format(suggestions)
end

---Fan out to every enabled provider and merge the results (ISS-012, ISS-014).
---
---`callback` is always invoked exactly once. For synchronous providers it is
---invoked before `collect` returns, which is what lets `generate()` keep a
---meaningful return value for callers that do not pass a callback.
---@param context table
---@param callback fun(err: string|nil, raw: table[])
function M.collect(context, callback)
  local enabled = providers.enabled_for(context)

  if #enabled == 0 then
    callback(nil, {})
    return
  end

  local raw = {}
  local errors = {}
  local outstanding = #enabled
  local done = false
  local timers = {}

  -- A provider that never calls back, calls back twice, or exceeds its timeout
  -- must not stall or duplicate the whole cycle.
  local function finish()
    if done then
      return
    end
    done = true
    for _, timer in ipairs(timers) do
      pcall(vim.fn.timer_stop, timer)
    end
    -- Errors are reported alongside results rather than replacing them: one
    -- provider failing must not discard another's suggestions, but it must not
    -- be silent either.
    callback(nil, raw, errors)
  end

  for _, provider in ipairs(enabled) do
    local settled = false

    local function settle(err, suggestions)
      if settled or done then
        return
      end
      settled = true

      if err then
        table.insert(errors, { provider = provider.name, err = err })
      else
        for _, s in ipairs(suggestions or {}) do
          s.provider = s.provider or provider.name
          table.insert(raw, s)
        end
      end

      outstanding = outstanding - 1
      if outstanding == 0 then
        finish()
      end
    end

    -- A provider knows its own latency better than the global default does;
    -- killing it earlier produces a confusing failure rather than a timeout.
    local timeout = provider.get_timeout and provider.get_timeout() or config.get().provider_timeout_ms
    if timeout and timeout > 0 and not provider.synchronous then
      table.insert(
        timers,
        vim.fn.timer_start(timeout, function()
          if not settled then
            pcall(provider.cancel)
            settle("timeout", nil)
          end
        end)
      )
    end

    local ok, err = pcall(provider.generate, context, settle)
    if not ok then
      settle(tostring(err), nil)
    end
  end
end

---Full pipeline.
---
---With no callback, returns the suggestions produced by synchronous providers
---(the rule engine). With a callback, async providers deliver through it.
---@param context table
---@param callback fun(err: string|nil, suggestions: table[], errors: table[])|nil
---@return table[] suggestions ready for display (empty if all providers are async)
function M.generate(context, callback)
  if not context or not context.buffer then
    if callback then
      callback(nil, {}, {})
    end
    return {}
  end

  local result = {}

  M.collect(context, function(err, raw, errors)
    local suggestions = err and {} or M.pipeline(raw)
    result = suggestions
    if callback then
      callback(err, suggestions, errors or {})
    end
  end)

  return result
end

return M
