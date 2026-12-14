-- Telemetry.
--
-- Disabled by default and intentionally transport-free: nothing in this module
-- performs network I/O. Events are buffered in memory only, so enabling it
-- cannot leak buffer contents.

local M = {}

M._enabled = false
M._events = {}
M._max_events = 500

function M.initialize()
  local config = require("pair.config")
  M._enabled = config.get().telemetry.enabled == true
  M._events = {}
  return M
end

---@return boolean
function M.is_enabled()
  return M._enabled
end

function M.enable()
  M._enabled = true
end

function M.disable()
  M._enabled = false
end

M.opt_in = M.enable
M.opt_out = M.disable

---Record an event locally. No-op when disabled.
---@param event string
---@param data table|nil
function M.track(event, data)
  if not M._enabled then
    return
  end

  if #M._events >= M._max_events then
    table.remove(M._events, 1)
  end

  table.insert(M._events, {
    event = event,
    data = data,
    timestamp = os.time(),
    session_id = require("pair.core.state_manager").get_state().session.id,
  })
end

---@return table[]
function M.get_events()
  return M._events
end

function M.clear_data()
  M._events = {}
end

---Aggregate counters for `:PairDebug` / health output.
---@return table
function M.collect_session_data()
  local state = require("pair.core.state_manager")
  local stats = state.get_statistics()

  return {
    session_id = state.get_state().session.id,
    duration_ms = stats.session_duration_ms,
    accepted = stats.accepted,
    rejected = stats.rejected,
    acceptance_rate = stats.acceptance_rate,
    buffered_events = #M._events,
  }
end

return M
