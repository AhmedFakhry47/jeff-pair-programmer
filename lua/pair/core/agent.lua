-- Pair Agent.
-- Owns autocmds, per-buffer debouncers and the analyse -> render cycle.

local config = require("pair.config")
local context_builder = require("pair.core.context_builder")
local generator = require("pair.core.recommendation_generator")
local state = require("pair.core.state_manager")
local ui = require("pair.ui.rendering_engine")
local Debouncer = require("pair.debounce")

local M = {}

M._running = false
M._augroup = nil
M._debouncers = {} -- bufnr -> Debouncer
M._attached = {} -- bufnr -> true

local DIAG_NS = vim.api.nvim_create_namespace("pair_suggestions")

local SEVERITY_MAP = {
  error = vim.diagnostic.severity.ERROR,
  warning = vim.diagnostic.severity.WARN,
  info = vim.diagnostic.severity.INFO,
  hint = vim.diagnostic.severity.HINT,
}

---Report an internal error once, without spamming on every keystroke.
local notified = {}
local function notify_once(key, msg, level)
  if notified[key] then
    return
  end
  notified[key] = true
  vim.schedule(function()
    vim.notify("pair.nvim: " .. msg, level or vim.log.levels.ERROR)
  end)
end

---@param bufnr integer
---@return boolean
function M.is_supported_filetype(bufnr)
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return false
  end
  local ft = vim.api.nvim_get_option_value("filetype", { buf = bufnr })
  return config.supports_filetype(ft)
end

---@param bufnr integer
---@return boolean
local function is_analysable(bufnr)
  if not vim.api.nvim_buf_is_valid(bufnr) or not vim.api.nvim_buf_is_loaded(bufnr) then
    return false
  end
  -- Skip special buffers (terminals, help, our own panel, quickfix...).
  local buftype = vim.api.nvim_get_option_value("buftype", { buf = bufnr })
  if buftype ~= "" then
    return false
  end
  if vim.api.nvim_buf_line_count(bufnr) > config.get().analysis.max_lines then
    return false
  end
  return M.is_supported_filetype(bufnr)
end

---Publish suggestions as diagnostics in their own namespace.
---@param bufnr integer
---@param suggestions table[]
local function publish_diagnostics(bufnr, suggestions)
  if not config.get().lsp.publish_diagnostics then
    return
  end

  local diagnostics = {}
  local line_count = vim.api.nvim_buf_line_count(bufnr)
  for _, s in ipairs(suggestions) do
    local lnum = math.min(math.max(s.lnum, 1), line_count) - 1
    table.insert(diagnostics, {
      lnum = lnum,
      col = 0,
      severity = SEVERITY_MAP[s.severity] or vim.diagnostic.severity.INFO,
      message = string.format("%s: %s", s.title, s.reason),
      source = "pair",
      code = s.rule,
    })
  end

  vim.diagnostic.set(DIAG_NS, bufnr, diagnostics)
end

-- One in-flight request per buffer. A newer request supersedes an older one,
-- and a result is discarded if the buffer changed while it was in flight.
M._requests = {}

---Deliver a completed analysis to state, diagnostics and the panel.
---@param bufnr integer
---@param suggestions table[]
local function apply_result(bufnr, suggestions)
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return
  end
  state.set_suggestions(bufnr, suggestions)
  publish_diagnostics(bufnr, suggestions)
  ui.show_recommendations(suggestions, bufnr)
end

---Analyse a buffer now (bypasses the debouncer).
---
---Synchronous providers (the rule engine) deliver before this returns, so the
---return value is still meaningful. Asynchronous providers deliver later via
---the panel; pass `callback` to observe them.
---@param bufnr integer|nil
---@param callback fun(suggestions: table[])|nil
---@return table[] suggestions from synchronous providers
function M.analyze(bufnr, callback)
  bufnr = bufnr or vim.api.nvim_get_current_buf()

  if state.is_ignoring() or not is_analysable(bufnr) then
    if callback then
      callback({})
    end
    return {}
  end

  -- Supersede any request already in flight for this buffer.
  local previous = M._requests[bufnr]
  if previous then
    previous.cancelled = true
  end

  local request = {
    cancelled = false,
    changedtick = vim.api.nvim_buf_get_changedtick(bufnr),
  }
  M._requests[bufnr] = request

  local delivered = {}

  local ok, err = pcall(function()
    local context = context_builder.capture(bufnr)

    generator.generate(context, function(gen_err, suggestions)
      if gen_err then
        notify_once("analyze", "analysis failed: " .. tostring(gen_err))
        return
      end

      local function deliver()
        -- Drop superseded requests and results that describe code the user has
        -- already changed: the line numbers would point at the wrong text.
        if request.cancelled or not vim.api.nvim_buf_is_valid(bufnr) then
          return
        end
        if vim.api.nvim_buf_get_changedtick(bufnr) ~= request.changedtick then
          return
        end

        local filtered =
          require("pair.integrations.lsp").suppress_overlapping(bufnr, suggestions)
        delivered = filtered
        apply_result(bufnr, filtered)
        if callback then
          callback(filtered)
        end
      end

      -- Provider callbacks may arrive on any thread/context; buffer and window
      -- APIs must only be touched on the main loop.
      if vim.in_fast_event() then
        vim.schedule(deliver)
      else
        deliver()
      end
    end)
  end)

  if not ok then
    notify_once("analyze", "analysis failed: " .. tostring(err))
    return {}
  end

  return delivered
end

---@param bufnr integer
---@return table debouncer
local function debouncer_for(bufnr)
  local existing = M._debouncers[bufnr]
  if existing then
    return existing
  end

  local d = Debouncer.create(function()
    M.analyze(bufnr)
  end, config.get().delay_ms)

  M._debouncers[bufnr] = d
  return d
end

---Queue an analysis after the debounce window.
---@param bufnr integer
function M.schedule_analysis(bufnr)
  if not config.get().auto_trigger or not is_analysable(bufnr) then
    return
  end
  debouncer_for(bufnr):delay()
end

---Attach the agent to a buffer. Idempotent.
---@param bufnr integer|nil
function M.attach(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  if not is_analysable(bufnr) or M._attached[bufnr] then
    return false
  end

  M._attached[bufnr] = true
  state.register_buffer(bufnr, context_builder.detect_language(bufnr))
  M.schedule_analysis(bufnr)
  return true
end

---Detach and clean up everything owned for a buffer.
---@param bufnr integer
function M.detach(bufnr)
  if M._debouncers[bufnr] then
    M._debouncers[bufnr]:dispose()
    M._debouncers[bufnr] = nil
  end
  if M._requests[bufnr] then
    M._requests[bufnr].cancelled = true
    M._requests[bufnr] = nil
  end
  M._attached[bufnr] = nil
  state.cleanup_buffer(bufnr)
  if vim.api.nvim_buf_is_valid(bufnr) then
    vim.diagnostic.reset(DIAG_NS, bufnr)
  end
end

---@return boolean
function M.is_attached(bufnr)
  return M._attached[bufnr] == true
end

-- Suggestion actions ---------------------------------------------------

function M.accept()
  local suggestion = ui.current_suggestion()
  if not suggestion then
    return
  end
  state.accept_suggestion(ui.state.source_bufnr, suggestion)
  ui.goto_suggestion(suggestion)
  ui.remove(ui.state.cursor)
end

function M.reject()
  local suggestion = ui.current_suggestion()
  if not suggestion then
    return
  end
  state.reject_suggestion(ui.state.source_bufnr, suggestion)
  ui.remove(ui.state.cursor)
end

function M.ignore_all()
  local bufnr = vim.api.nvim_get_current_buf()
  state.ignore_all(bufnr)
  ui.show_recommendations({}, bufnr)
  ui.close()
  vim.diagnostic.reset(DIAG_NS, bufnr)
  vim.notify("pair.nvim: suggestions paused (:PairResume to re-enable)", vim.log.levels.INFO)
end

---Full detail for the selected suggestion.
function M.explain()
  local s = ui.current_suggestion()
  if not s then
    vim.notify("pair.nvim: no suggestion selected", vim.log.levels.INFO)
    return
  end
  vim.notify(
    string.format(
      "[%s] %s\nline %d: %s\n\n%s\nconfidence %d%%  category %s",
      s.rule,
      s.title,
      s.lnum,
      s.text,
      s.reason,
      math.floor(s.confidence * 100),
      s.category
    ),
    vim.log.levels.INFO
  )
end

-- Autocmds -------------------------------------------------------------

---Register autocmds in a single cleared augroup, so `setup()` is idempotent.
function M.register_hooks()
  M._augroup = vim.api.nvim_create_augroup("pair_agent", { clear = true })

  local function on(events, callback)
    vim.api.nvim_create_autocmd(events, {
      group = M._augroup,
      callback = function(event)
        local ok, err = pcall(callback, event)
        if not ok then
          notify_once("autocmd:" .. tostring(event.event), tostring(err))
        end
      end,
    })
  end

  on({ "BufEnter", "BufWinEnter" }, function(event)
    M.attach(event.buf)
  end)

  on({ "TextChanged", "TextChangedI", "InsertLeave" }, function(event)
    M.schedule_analysis(event.buf)
  end)

  on({ "BufDelete", "BufWipeout" }, function(event)
    M.detach(event.buf)
  end)

  on({ "VimLeavePre" }, function()
    M.stop()
  end)

  -- Keep the panel glued to the right edge when the UI resizes.
  on({ "VimResized" }, function()
    if ui.is_open() then
      ui.open()
    end
  end)
end

---Global keymaps. Only `<leader>`-prefixed entries, never bare motions.
function M.setup_keymaps()
  local km = config.get().keymaps.global or {}

  local function map(lhs, fn, desc)
    if lhs and lhs ~= false then
      vim.keymap.set("n", lhs, fn, { silent = true, desc = desc })
    end
  end

  map(km.toggle, function()
    ui.toggle()
  end, "pair: toggle suggestion panel")
  map(km.explain, M.explain, "pair: explain suggestion")
  map(km.ignore, M.ignore_all, "pair: pause suggestions")
end

function M.start()
  if M._running then
    return M
  end
  state.initialize()
  ui.setup(config.get().ui)
  M.register_hooks()
  M.setup_keymaps()
  M._running = true

  -- Pick up the buffer that is already open at setup time.
  vim.schedule(function()
    M.attach(vim.api.nvim_get_current_buf())
  end)

  return M
end

function M.stop()
  for bufnr in pairs(M._debouncers) do
    M.detach(bufnr)
  end
  if M._augroup then
    pcall(vim.api.nvim_del_augroup_by_id, M._augroup)
    M._augroup = nil
  end
  ui.dispose()
  M._running = false
end

---@return boolean
function M.is_running()
  return M._running
end

M.diagnostic_namespace = DIAG_NS

return M
