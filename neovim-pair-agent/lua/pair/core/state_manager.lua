-- State Manager.
-- Session state, per-buffer tracking and accept/reject statistics.

local uv = vim.uv or vim.loop

local M = {}

---Monotonic milliseconds. Used for durations so they can never go negative
---(the old code subtracted `os.clock()` - CPU time - from `os.time()`).
---@return number
local function now_ms()
  return math.floor(uv.hrtime() / 1e6)
end

---`vim.fn.uuid()` does not exist. Build an id from the monotonic clock plus
---randomness, which is plenty for correlating a local session.
---@return string
local function new_session_id()
  math.randomseed(os.time() + now_ms() % 1000)
  return string.format("%x-%04x", uv.hrtime(), math.random(0, 0xFFFF))
end

---Normalise a buffer handle. Throughout the Neovim API `0` means "current
---buffer", but as a *table key* it is literally 0 - which would silently
---bucket state under the wrong entry.
---@param bufnr integer|nil
---@return integer
local function resolve(bufnr)
  if bufnr == nil or bufnr == 0 then
    return vim.api.nvim_get_current_buf()
  end
  return bufnr
end

---@return table
function M.load_default()
  return {
    session = {
      id = new_session_id(),
      started_at = os.time(),
      started_mono_ms = now_ms(),
    },
    preferences = {},
    buffers = {},
    actions = {},
    statistics = {
      total_suggestions = 0,
      accepted = 0,
      rejected = 0,
      ignored = 0,
    },
    last_action = nil,
    ignore_all = false,
  }
end

M._data = M.load_default()

---Reset all state. Called by `pair.setup()`, so `get_state()` is never nil.
function M.initialize()
  M._data = M.load_default()
  return M._data
end

---@return table
function M.get_state()
  if not M._data then
    M.initialize()
  end
  return M._data
end

---@return number milliseconds since the session started
function M.session_duration_ms()
  return now_ms() - M.get_state().session.started_mono_ms
end

---@param bufnr integer
---@param language string|nil
function M.register_buffer(bufnr, language)
  bufnr = resolve(bufnr)
  local state = M.get_state()
  local existing = state.buffers[bufnr]
  if existing then
    existing.last_seen = os.time()
    existing.language = language or existing.language
    return existing
  end

  state.buffers[bufnr] = {
    registered_at = os.time(),
    last_seen = os.time(),
    language = language,
    suggestions_count = 0,
    suggestions = {},
  }
  return state.buffers[bufnr]
end

---@param bufnr integer
---@return table
function M.get_buffer_state(bufnr)
  return M.get_state().buffers[resolve(bufnr)] or {}
end

---Store the suggestion list currently shown for a buffer.
---@param bufnr integer
---@param suggestions table[]
function M.set_suggestions(bufnr, suggestions)
  local buf = M.register_buffer(bufnr)
  buf.suggestions = suggestions
  buf.suggestions_count = #suggestions
  local state = M.get_state()
  state.statistics.total_suggestions = state.statistics.total_suggestions + #suggestions
end

---@param bufnr integer
---@return table[]
function M.get_suggestions(bufnr)
  return M.get_buffer_state(bufnr).suggestions or {}
end

local function record(kind, bufnr, suggestion)
  local state = M.get_state()
  state.statistics[kind] = (state.statistics[kind] or 0) + 1
  state.last_action = {
    type = kind,
    bufnr = bufnr,
    rule = suggestion and suggestion.rule,
    lnum = suggestion and suggestion.lnum,
    timestamp = os.time(),
  }
  M.track_action(kind)
end

function M.accept_suggestion(bufnr, suggestion)
  record("accepted", bufnr, suggestion)
end

function M.reject_suggestion(bufnr, suggestion)
  record("rejected", bufnr, suggestion)
end

function M.ignore_all(bufnr)
  M.get_state().ignore_all = true
  record("ignored", bufnr, nil)
end

function M.resume()
  M.get_state().ignore_all = false
end

---@return boolean
function M.is_ignoring()
  return M.get_state().ignore_all == true
end

---@param action string
function M.track_action(action)
  local actions = M.get_state().actions
  actions[action] = (actions[action] or 0) + 1
end

---@return table
function M.get_statistics()
  local stats = vim.deepcopy(M.get_state().statistics)
  stats.session_duration_ms = M.session_duration_ms()
  local reviewed = stats.accepted + stats.rejected
  stats.acceptance_rate = reviewed > 0 and (stats.accepted / reviewed) or 0
  return stats
end

---Actually persist the value (the old version assigned the key to itself).
---@param key string
---@param value any
function M.update_preferences(key, value)
  M.get_state().preferences[key] = value
end

---@param key string
---@return any
function M.get_preference(key)
  return M.get_state().preferences[key]
end

---Drop per-buffer state so long sessions do not grow unbounded.
---@param bufnr integer
function M.cleanup_buffer(bufnr)
  local state = M.get_state()
  state.buffers[resolve(bufnr)] = nil
end

return M
