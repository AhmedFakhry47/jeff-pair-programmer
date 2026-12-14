-- Debounce utility.
--
-- `Debouncer.create()` returns an *instance* whose metatable carries the
-- methods, so `d:delay()` works. The previous implementation returned a plain
-- table (no metatable) while defining methods with `:` on the module, which
-- meant every call site raised "attempt to call a nil value".

local Debouncer = {}
Debouncer.__index = Debouncer

---@param func function      callback to debounce
---@param delay number|nil   delay in milliseconds (default 100)
---@return table debouncer
function Debouncer.create(func, delay)
  assert(type(func) == "function", "Debouncer.create: func must be a function")

  -- NOTE: the field is `delay_ms`, not `delay`. With `__index = Debouncer`,
  -- an instance field named `delay` would shadow the `delay()` method and
  -- every call site would fail with "attempt to call a number value".
  return setmetatable({
    func = func,
    delay_ms = math.max(0, math.floor(tonumber(delay) or 100)),
    timer = nil,
    cancelled = false,
  }, Debouncer)
end

---Stop any pending invocation without running it.
function Debouncer:cancel()
  if self.timer then
    pcall(vim.fn.timer_stop, self.timer)
    self.timer = nil
  end
end

---Invoke immediately, cancelling anything pending.
function Debouncer:call(...)
  self:cancel()
  if not self.cancelled then
    self.func(...)
  end
end

---Schedule an invocation, resetting the timer if one is already pending.
function Debouncer:delay()
  if self.cancelled then
    return
  end

  self:cancel()

  self.timer = vim.fn.timer_start(self.delay_ms, function()
    self.timer = nil
    if not self.cancelled then
      -- Guard the user callback: an error inside a timer would otherwise
      -- surface as a traceback on every keystroke.
      local ok, err = pcall(self.func)
      if not ok then
        vim.schedule(function()
          vim.notify("pair.nvim: debounced callback failed: " .. tostring(err), vim.log.levels.ERROR)
        end)
      end
    end
  end)
end

---@return number milliseconds remaining, 0 when idle
function Debouncer:get_remaining()
  if self.timer then
    local ok, remaining = pcall(vim.fn.timer_info, self.timer)
    if ok and remaining and remaining[1] then
      return remaining[1].time or 0
    end
  end
  return 0
end

---@return boolean
function Debouncer:is_pending()
  return self.timer ~= nil
end

---Permanently disable this debouncer (used on BufDelete / plugin teardown).
function Debouncer:dispose()
  self.cancelled = true
  self:cancel()
end

-- Historical alias.
Debouncer.cancel_immediately = Debouncer.dispose

return Debouncer
