-- Pair Agent.
-- Owns autocmds, per-buffer debouncers and the analyse -> render cycle.

local config = require("pair.config")
local context_builder = require("pair.core.context_builder")
local generator = require("pair.core.recommendation_generator")
local state = require("pair.core.state_manager")
local ui = require("pair.ui.rendering_engine")
local ghost = require("pair.ui.ghost")
local Debouncer = require("pair.debounce")
local feedback = require("pair.core.feedback")
local ranker = require("pair.core.ranker")
local indent = require("pair.core.indent")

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
---Context shared by every feedback record for a buffer.
---@param bufnr integer
---@return table
local function feedback_extra(bufnr)
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return {}
  end
  return {
    lang = vim.api.nvim_get_option_value("filetype", { buf = bufnr }),
    buffer_lines = vim.api.nvim_buf_line_count(bufnr),
    path = vim.api.nvim_buf_get_name(bufnr),
    shown_ms = M._shown_at[bufnr] and vim.uv.hrtime() / 1e6 - M._shown_at[bufnr] or nil,
  }
end

M._shown_at = {}

---@param bufnr integer
---@param suggestions table[]
local function apply_result(bufnr, suggestions)
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return
  end
  state.set_suggestions(bufnr, suggestions)
  publish_diagnostics(bufnr, suggestions)
  ui.show_recommendations(suggestions, bufnr)

  -- Draw the completion where the cursor is. The panel still lists it; this is
  -- a second surface onto the same suggestion, not a second suggestion.
  ghost.clear()
  for _, suggestion in ipairs(suggestions) do
    if suggestion.category == "completion" and suggestion.fix then
      ghost.show(bufnr, suggestion)
      break
    end
  end

  M._shown_at[bufnr] = vim.uv.hrtime() / 1e6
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
  -- `0` means the current buffer everywhere in the Neovim API; resolving it
  -- here keeps request tracking and feedback keyed on the real handle.
  if bufnr == nil or bufnr == 0 then
    bufnr = vim.api.nvim_get_current_buf()
  end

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

    generator.generate(context, function(gen_err, suggestions, provider_errors)
      if gen_err then
        notify_once("analyze", "analysis failed: " .. tostring(gen_err))
        return
      end

      -- A provider that refused or failed must say so once, rather than
      -- leaving the user wondering why no suggestions appeared. Kinds the
      -- provider has already explained in context are not repeated here.
      local already_explained = { cancelled = true, timeout = true, unreachable = true }
      for _, failure in ipairs(provider_errors or {}) do
        if not already_explained[failure.err] then
          notify_once(
            "provider:" .. failure.provider .. ":" .. tostring(failure.err),
            string.format("provider '%s': %s", failure.provider, tostring(failure.err)),
            vim.log.levels.WARN
          )
        end
      end

      -- Stamp each suggestion with the tick it was computed against, so an
      -- accept can detect that the buffer has moved on.
      for _, s in ipairs(suggestions or {}) do
        s.changedtick = request.changedtick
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

        -- Replace hand-written confidences with the learned probability
        -- before anything is filtered or displayed (ISS-018).
        ranker.apply(suggestions, feedback_extra(bufnr))

        local filtered = require("pair.integrations.lsp").suppress_overlapping(bufnr, suggestions)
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
  if bufnr == nil or bufnr == 0 then
    bufnr = vim.api.nvim_get_current_buf()
  end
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
  -- Suggestions shown but never acted on are the majority class, and the most
  -- informative negatives for a ranker.
  for _, suggestion in ipairs(state.get_suggestions(bufnr) or {}) do
    feedback.record(suggestion, "ignored", feedback_extra(bufnr))
  end
  M._shown_at[bufnr] = nil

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
  context_builder.forget(bufnr)
  require("pair.core.graph").forget(bufnr)
  if vim.api.nvim_buf_is_valid(bufnr) then
    vim.diagnostic.reset(DIAG_NS, bufnr)
  end
end

---@return boolean
function M.is_attached(bufnr)
  return M._attached[bufnr] == true
end

-- Suggestion actions ---------------------------------------------------

---Re-indent model output to match the buffer. Kept as the public name; the
---implementation lives in pair.core.indent so providers can share it.
---@param lines string[]
---@param bufnr integer
---@param base_indent string
---@return string[]
function M.reindent(lines, bufnr, base_indent)
  return indent.reindent(lines, bufnr, base_indent)
end

---Apply a suggestion's fix as a single undoable edit (ISS-013).
---@param bufnr integer
---@param fix table
---@return boolean ok
---@return string|nil err
function M.apply_fix(bufnr, fix)
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return false, "buffer is no longer valid"
  end

  local line_count = vim.api.nvim_buf_line_count(bufnr)
  if fix.start_lnum > line_count then
    return false, "the suggestion refers to a line that no longer exists"
  end

  -- nvim_buf_set_text is 0-indexed; rule fixes are 1-indexed lines.
  local start_row = fix.start_lnum - 1
  local start_col = fix.start_col
  local end_row = fix.end_lnum - 1
  local end_col = fix.end_col

  -- A delete_line fix spans [this line, next line) so the trailing newline is
  -- removed with it. On the *last* line there is no next line to anchor to;
  -- clamping forward would leave an empty line behind, so anchor backwards to
  -- the end of the previous line instead and take the preceding newline.
  if end_row > line_count - 1 then
    if start_row > 0 then
      local prev = vim.api.nvim_buf_get_lines(bufnr, start_row - 1, start_row, false)[1] or ""
      start_row = start_row - 1
      start_col = #prev
    end
    end_row = line_count - 1
    end_col = #(vim.api.nvim_buf_get_lines(bufnr, end_row, end_row + 1, false)[1] or "")
  end

  local ok, err = pcall(vim.api.nvim_buf_set_text, bufnr, start_row, start_col, end_row, end_col, fix.replacement)

  if not ok then
    return false, tostring(err)
  end
  return true, nil
end

---Accept the selected suggestion: apply its fix if it has one, otherwise jump
---to the line. Suggestions without a fix are labelled "go to" in the panel.
function M.accept()
  local suggestion = ui.current_suggestion()
  if not suggestion then
    return
  end

  local bufnr = ui.state.source_bufnr
  local index = ui.state.cursor

  if suggestion.fix and bufnr then
    -- Refuse to edit a buffer that changed after the suggestion was produced:
    -- the recorded columns would land on different text.
    local tick = vim.api.nvim_buf_is_valid(bufnr) and vim.api.nvim_buf_get_changedtick(bufnr) or nil
    if suggestion.changedtick and tick and suggestion.changedtick ~= tick then
      vim.notify("pair.nvim: buffer changed since this suggestion was made - re-run :PairAnalyze", vim.log.levels.WARN)
      ui.remove(index)
      return
    end

    local applied, err = M.apply_fix(bufnr, suggestion.fix)
    if not applied then
      vim.notify("pair.nvim: could not apply fix: " .. tostring(err), vim.log.levels.ERROR)
      return
    end

    state.accept_suggestion(bufnr, suggestion)
    feedback.record(suggestion, "accepted", feedback_extra(bufnr))
    ui.remove(index)
    -- The buffer changed, so every other suggestion's line numbers are now
    -- suspect. Re-analyse rather than show stale rows.
    M.schedule_analysis(bufnr)
    return
  end

  state.accept_suggestion(bufnr, suggestion)
  feedback.record(suggestion, "accepted", feedback_extra(bufnr))
  ui.goto_suggestion(suggestion)
  ui.remove(index)
end

---Do two fixes touch the same span? Overlapping edits cannot both be applied
---against one snapshot - the second would land on text the first rewrote.
---@param a table
---@param b table
---@return boolean
local function fixes_overlap(a, b)
  if a.end_lnum < b.start_lnum or b.end_lnum < a.start_lnum then
    return false
  end
  -- Same line: compare columns. Ranges are [start, end).
  if a.end_lnum == b.start_lnum and a.start_lnum ~= b.start_lnum then
    return a.end_col > b.start_col
  end
  if b.end_lnum == a.start_lnum and a.start_lnum ~= b.start_lnum then
    return b.end_col > a.start_col
  end
  return a.start_col < b.end_col and b.start_col < a.end_col
end

---Apply the FIRST LINE of a suggestion, returning what is left (ISS-035).
---
---Shared by the panel keymaps and the inline ghost, so "one line" means the
---same thing wherever it is pressed.
---@param bufnr integer
---@param suggestion table
---@return table|nil remainder nil when the whole thing was applied
---@return string|nil err
function M.apply_first_line(bufnr, suggestion)
  return M.apply_lines(bufnr, suggestion, 1)
end

---Apply the first `count` CONTENT lines of a suggestion (ISS-037).
---
---Counted in content lines, not array entries: a leading blank is a
---positioning instruction ("start on the next line"), so it travels with the
---first real line rather than counting as one.
---
---Taking line 5 means taking 1 through 5. The lines are sequential code; line
---5 without its predecessors is not a thing anyone can insert.
---@param bufnr integer
---@param suggestion table
---@param count integer how many content lines to take
---@return table|nil remainder
---@return string|nil err
function M.apply_lines(bufnr, suggestion, count)
  local lines = vim.deepcopy(suggestion.fix.replacement or {})

  local take = 0
  local content = 0
  for index, line in ipairs(lines) do
    take = index
    if line:gsub("%s+$", "") ~= "" then
      content = content + 1
      if content >= math.max(1, count or 1) then
        break
      end
    end
  end

  if #lines <= take then
    local ok, err = M.apply_fix(bufnr, suggestion.fix)
    if not ok then
      return nil, err
    end
    return nil, nil
  end

  local head = vim.list_slice(lines, 1, take)
  local rest = vim.list_slice(lines, take + 1, #lines)

  local ok, err = M.apply_fix(bufnr, {
    kind = #head > 1 and "insert_lines" or "insert",
    start_lnum = suggestion.fix.start_lnum,
    start_col = suggestion.fix.start_col,
    end_lnum = suggestion.fix.end_lnum,
    end_col = suggestion.fix.end_col,
    replacement = head,
  })
  if not ok then
    return nil, err
  end

  -- Count the suggestion once however many lines are taken from it, or the
  -- ranker sees one accepted completion as several.
  if not suggestion._partially_accepted then
    suggestion._partially_accepted = true
    pcall(feedback.record, suggestion, "accepted", feedback_extra(bufnr))
  end

  local anchor_lnum = suggestion.fix.start_lnum + (#head - 1)
  local anchor_col = (#head == 1) and ((suggestion.fix.start_col or 0) + #head[1]) or #(head[#head] or "")

  local remainder = vim.tbl_deep_extend("force", {}, suggestion)
  remainder._partially_accepted = true
  -- Re-anchored to the buffer as it is NOW. Inheriting the original tick made
  -- the staleness guard reject the remainder, so <leader>aa after <leader>al
  -- silently applied nothing.
  remainder.changedtick = vim.api.nvim_buf_get_changedtick(bufnr)
  remainder.fix = {
    kind = "insert_lines",
    start_lnum = anchor_lnum,
    start_col = anchor_col,
    end_lnum = anchor_lnum,
    end_col = anchor_col,
    replacement = vim.list_extend({ "" }, rest),
  }
  remainder.text = rest[1]
  remainder.title = string.format("Complete %d more line(s): %s", #rest, (rest[1] or ""):gsub("^%s+", ""))

  pcall(vim.api.nvim_win_set_cursor, 0, {
    math.min(anchor_lnum, vim.api.nvim_buf_line_count(bufnr)),
    anchor_col,
  })

  -- The panel must offer the remainder, not the original block again.
  local current = state.get_suggestions(bufnr) or {}
  for index, entry in ipairs(current) do
    if entry == suggestion then
      current[index] = remainder
      break
    end
  end
  pcall(state.set_suggestions, bufnr, current)
  pcall(ui.show_recommendations, current, bufnr)

  return remainder, nil
end

---Apply the fix covering the cursor line (ISS-028).
---
---Panel selection is list order, not cursor position, so `accept` can edit
---somewhere the user is not looking. This is the "fix the thing I am on"
---operation.
---@param bufnr integer|nil
---@return boolean applied
function M.apply_current(bufnr)
  bufnr = (bufnr == nil or bufnr == 0) and vim.api.nvim_get_current_buf() or bufnr
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return false
  end

  local lnum = vim.api.nvim_win_get_cursor(0)[1]
  local candidates = {}
  for index, suggestion in ipairs(state.get_suggestions(bufnr) or {}) do
    local fix = suggestion.fix
    if fix and lnum >= fix.start_lnum and lnum <= fix.end_lnum then
      table.insert(candidates, { index = index, suggestion = suggestion })
    end
  end

  if #candidates == 0 then
    vim.notify(string.format("pair.nvim: no applyable fix on line %d", lnum), vim.log.levels.INFO)
    return false
  end

  -- More than one fix on a line is possible; take the most confident.
  table.sort(candidates, function(a, b)
    return (a.suggestion.confidence or 0) > (b.suggestion.confidence or 0)
  end)

  local chosen = candidates[1]

  -- Refuse to edit a buffer that moved on since the suggestion was made.
  local tick = vim.api.nvim_buf_get_changedtick(bufnr)
  if chosen.suggestion.changedtick and chosen.suggestion.changedtick ~= tick then
    vim.notify("pair.nvim: buffer changed since this suggestion was made - re-run :PairAnalyze", vim.log.levels.WARN)
    return false
  end

  -- One line, not the whole block: <leader>al is "take this much", while
  -- <leader>aa is "take all of it". When the ghost is showing this same
  -- suggestion, honour however far the highlight has been walked down it.
  local ghost_ui = require("pair.ui.ghost")
  local count = 1
  if ghost_ui.visible() and ghost_ui.state.suggestion == chosen.suggestion then
    count = ghost_ui.selected_count()
  end

  local remainder, err = M.apply_lines(bufnr, chosen.suggestion, count)
  if err then
    vim.notify("pair.nvim: could not apply: " .. tostring(err), vim.log.levels.ERROR)
    return false
  end

  if remainder == nil then
    -- Fully applied; drop it from the panel as accept() would.
    pcall(state.accept_suggestion, bufnr, chosen.suggestion)
    ui.remove(chosen.index)
    M.schedule_analysis(bufnr)
  elseif ghost_ui.visible() or ghost_ui.enabled() then
    -- Re-offer what is left where the cursor now is.
    ghost_ui.show(bufnr, remainder)
  end
  return true
end

---Apply mechanical fixes on save (ISS-038).
---
---Deliberately narrow: rule fixes only, above a confidence floor, computed
---fresh and synchronously so the edit matches the buffer being written rather
---than whatever the last async analysis happened to produce.
---@param bufnr integer
---@return integer applied
function M.auto_apply(bufnr)
  bufnr = (bufnr == nil or bufnr == 0) and vim.api.nvim_get_current_buf() or bufnr
  local cfg = config.get().auto_apply or {}
  if not cfg.on_save or not vim.api.nvim_buf_is_valid(bufnr) or not M._attached[bufnr] then
    return 0
  end

  -- Recompute rather than trust the panel: the buffer may have moved on since
  -- the last analysis, and applying a stale fix is how files get corrupted.
  --
  -- The rules provider directly, not the configured provider list: with the
  -- model enabled the generic path is asynchronous and returns nothing to a
  -- synchronous caller, so a save silently applied nothing. A save must not
  -- wait on a model anyway.
  local fresh = {}
  local ok = pcall(function()
    local context = context_builder.capture(bufnr)
    require("pair.providers.rules").generate(context, function(_, suggestions)
      fresh = generator.format(suggestions or {})
    end)
  end)
  if not ok then
    return 0
  end

  local allow = nil
  if type(cfg.rules) == "table" then
    allow = {}
    for _, id in ipairs(cfg.rules) do
      allow[id] = true
    end
  end

  local floor = cfg.min_confidence or 0.75
  local fixable = {}
  for _, suggestion in ipairs(fresh) do
    local eligible = suggestion.fix
      and suggestion.category ~= "completion"
      and (suggestion.confidence or 0) >= floor
      and (allow == nil or allow[suggestion.rule])
    if eligible then
      table.insert(fixable, suggestion)
    end
  end

  if #fixable == 0 then
    return 0
  end

  -- Bottom-up, so an edit never moves the coordinates of one still to come.
  table.sort(fixable, function(a, b)
    if a.fix.start_lnum ~= b.fix.start_lnum then
      return a.fix.start_lnum > b.fix.start_lnum
    end
    return a.fix.start_col > b.fix.start_col
  end)

  -- Start a fresh undo block before touching anything. Without this the
  -- batch joins onto whatever the user did last, so one `u` after saving
  -- would revert their typing as well as our fixes.
  local levels = vim.api.nvim_get_option_value("undolevels", { buf = bufnr })
  pcall(vim.api.nvim_set_option_value, "undolevels", levels, { buf = bufnr })

  local applied, first = 0, true
  for _, suggestion in ipairs(fixable) do
    if not first then
      pcall(vim.cmd, "silent! undojoin")
    end
    first = false
    local done = M.apply_fix(bufnr, suggestion.fix)
    if done then
      applied = applied + 1
      pcall(feedback.record, suggestion, "accepted", { source = "auto_apply" })
    end
  end

  if applied > 0 then
    vim.notify(string.format("pair.nvim: applied %d fix(es) on save", applied), vim.log.levels.INFO)
  end
  return applied
end

---Apply every applyable fix within a line range, as one undo step (ISS-028).
---
---Correctness comes from ordering, not from recomputing offsets: applied
---bottom-up, each edit only moves text below lines already done. Overlapping
---fixes are refused rather than guessed at - a partial apply corrupts the file,
---which is worse than doing nothing.
---@param bufnr integer|nil
---@param first_lnum integer|nil defaults to the whole buffer
---@param last_lnum integer|nil
---@return integer applied
---@return integer skipped
function M.apply_range(bufnr, first_lnum, last_lnum)
  bufnr = (bufnr == nil or bufnr == 0) and vim.api.nvim_get_current_buf() or bufnr
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return 0, 0
  end

  first_lnum = first_lnum or 1
  last_lnum = last_lnum or vim.api.nvim_buf_line_count(bufnr)
  if first_lnum > last_lnum then
    first_lnum, last_lnum = last_lnum, first_lnum
  end

  local suggestions = state.get_suggestions(bufnr) or {}
  local fixable, cursor_anchored = {}, {}
  for _, suggestion in ipairs(suggestions) do
    -- A fix counts as in range when its edit STARTS in range. A multi-line
    -- insertion anchored on the last selected line belongs to the selection.
    local fix = suggestion.fix
    local in_range = fix and fix.start_lnum >= first_lnum and fix.start_lnum <= last_lnum

    -- Completions are anchored to where the CURSOR was, not to a defect in the
    -- code. A rule fix means "line 17 has a debug statement" and stays true
    -- wherever the cursor goes; a completion means "write this here", and
    -- "here" expires the moment the cursor moves.
    --
    -- Applying one in bulk inserted a generated function body into the middle
    -- of an unrelated function, producing `return totals    totals = {}`.
    -- Bulk applies therefore take rule fixes only; completions are applied
    -- deliberately, at the cursor, via accept or apply_current.
    if in_range and suggestion.category == "completion" then
      table.insert(cursor_anchored, suggestion)
    elseif in_range then
      table.insert(fixable, suggestion)
    end
  end

  if #fixable == 0 then
    local scope = (first_lnum == 1 and last_lnum == vim.api.nvim_buf_line_count(bufnr)) and "this buffer"
      or string.format("lines %d-%d", first_lnum, last_lnum)
    vim.notify("pair.nvim: nothing to apply - no fix in " .. scope, vim.log.levels.INFO)
    return 0, 0
  end

  -- One stale suggestion means every recorded column is suspect. Abort the
  -- whole batch rather than apply an unknown prefix of it.
  local tick = vim.api.nvim_buf_get_changedtick(bufnr)
  for _, suggestion in ipairs(fixable) do
    if suggestion.changedtick and suggestion.changedtick ~= tick then
      vim.notify(
        "pair.nvim: buffer changed since these suggestions were made - re-run :PairAnalyze",
        vim.log.levels.WARN
      )
      return 0, #fixable
    end
  end

  -- Two phases, because position and confidence answer different questions.
  --
  -- Phase 1 - WHICH fixes win. Greedy by confidence: the most confident fix in
  -- an overlapping group is the one to keep. Selecting by position instead
  -- would let a weak fix win purely by sitting further right.
  table.sort(fixable, function(a, b)
    return (a.confidence or 0) > (b.confidence or 0)
  end)

  local chosen, skipped = {}, {}
  for _, suggestion in ipairs(fixable) do
    local conflict = false
    for _, kept in ipairs(chosen) do
      if fixes_overlap(suggestion.fix, kept.fix) then
        conflict = true
        break
      end
    end
    if conflict then
      table.insert(skipped, suggestion)
    else
      table.insert(chosen, suggestion)
    end
  end

  -- Phase 2 - in WHAT ORDER to apply them. Bottom-up, so each edit only moves
  -- text below the lines already done.
  local applied = chosen
  table.sort(applied, function(a, b)
    if a.fix.start_lnum ~= b.fix.start_lnum then
      return a.fix.start_lnum > b.fix.start_lnum
    end
    return a.fix.start_col > b.fix.start_col
  end)

  -- A single undo block: one `u` restores the original buffer.
  local ok = true
  local first = true
  for _, suggestion in ipairs(applied) do
    if not first then
      pcall(vim.cmd, "silent! undojoin")
    end
    first = false
    local done, err = M.apply_fix(bufnr, suggestion.fix)
    if not done then
      vim.notify("pair.nvim: could not apply fix: " .. tostring(err), vim.log.levels.ERROR)
      ok = false
      break
    end
    state.accept_suggestion(bufnr, suggestion)
    feedback.record(suggestion, "accepted", feedback_extra(bufnr))
  end

  if #skipped > 0 then
    vim.notify(
      string.format("pair.nvim: applied %d, skipped %d overlapping fix(es)", #applied, #skipped),
      vim.log.levels.WARN
    )
  end

  ui.show_recommendations(state.get_suggestions(bufnr) or {}, bufnr)
  M.schedule_analysis(bufnr)
  return ok and #applied or 0, #skipped
end

---Every applyable fix in the buffer.
---@param bufnr integer|nil
---@return integer applied
---@return integer skipped
function M.apply_all(bufnr)
  return M.apply_range(bufnr, nil, nil)
end

function M.reject()
  local suggestion = ui.current_suggestion()
  if not suggestion then
    return
  end
  state.reject_suggestion(ui.state.source_bufnr, suggestion)
  feedback.record(suggestion, "rejected", feedback_extra(ui.state.source_bufnr or 0))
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

---Full detail for the selected suggestion. With the model enabled this opens
---a conversation about it instead of printing a canned string (ISS-024).
function M.explain()
  local s = ui.current_suggestion()
  if not s then
    vim.notify("pair.nvim: no suggestion selected", vim.log.levels.INFO)
    return
  end

  if require("pair.providers.chat").available() then
    require("pair.chat").ask_about_suggestion(s)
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

  -- FileType matters for lazy-loaded setups: a plugin manager typically starts
  -- the agent at VeryLazy, long after BufEnter fired for the file the user
  -- opened, and before that point the buffer may not even have a filetype yet.
  -- Without this the first buffer of a session is never attached.
  on({ "BufEnter", "BufWinEnter", "FileType" }, function(event)
    M.attach(event.buf)
  end)

  on({ "TextChanged", "TextChangedI", "InsertLeave" }, function(event)
    -- Attach lazily: a plugin manager can start the agent after the buffer was
    -- opened, and the scheduled attach in start() can lose the race with the
    -- first keystroke. attach() is idempotent and cheap, so making typing
    -- self-healing is better than depending on event ordering.
    M.attach(event.buf)
    M.schedule_analysis(event.buf)
  end)

  -- A ghost describes one cursor position. Any move away from it, or any edit
  -- that is not the one it proposed, makes it a lie.
  on({ "CursorMoved", "InsertLeave", "BufLeave" }, function()
    ghost.clear()
  end)

  -- Apply mechanical fixes on write, if asked to (ISS-038). Rules only and
  -- synchronous: a save must not wait on a model, and a completion is
  -- cursor-anchored so it has no business being applied by a file write.
  on({ "BufWritePre" }, function(event)
    M.auto_apply(event.buf)
  end)

  on({ "BufDelete", "BufWipeout" }, function(event)
    require("pair.core.completion_cache").forget(event.buf)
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

---Is this insert-mode mapping someone else's to keep?
---
---Neovim ships its own insert-mode <Tab> (snippet jump), so "is anything
---mapped?" is always true and refusing on that basis means the feature never
---binds on a clean install. Built-in mappings carry a negative sid, and our
---fallthrough re-sends the key so the default still runs underneath. A mapping
---from a user or another plugin is a different matter.
---@param existing table|nil result of maparg(key, "i", false, true)
---@return boolean
function M.key_is_taken(existing)
  if type(existing) ~= "table" or existing.lhs == nil then
    return false
  end
  return (existing.sid or 0) >= 0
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

  -- Act on suggestions from the code buffer, so accepting does not require
  -- jumping into the panel and back out again.
  map(km.apply, M.accept, "pair: apply the selected suggestion")
  -- Insert-mode accept for the inline preview. Falls through to whatever the
  -- key normally does when no ghost is showing, so it does not become a dead
  -- key the rest of the time.
  local ghost_cfg = (config.get().ui or {}).ghost or {}
  if ghost_cfg.enabled ~= false then
    -- Two accept keys: the whole block, or one line of it. Both fall through
    -- to the key's normal behaviour when no ghost is showing, so neither
    -- becomes a dead key the rest of the time.
    local bindings = {
      { key = ghost_cfg.accept_key, fn = ghost.accept, desc = "pair: accept the inline completion" },
      { key = ghost_cfg.accept_line_key, fn = ghost.accept_line, desc = "pair: accept one line of the completion" },
      {
        key = ghost_cfg.next_line_key,
        fn = function()
          ghost.select(1)
        end,
        desc = "pair: extend the completion selection by a line",
      },
      {
        key = ghost_cfg.prev_line_key,
        fn = function()
          ghost.select(-1)
        end,
        desc = "pair: shrink the completion selection by a line",
      },
    }

    for _, binding in ipairs(bindings) do
      local key = binding.key
      if key and key ~= false then
        if M.key_is_taken(vim.fn.maparg(key, "i", false, true)) then
          if not M._ghost_key_warned then
            M._ghost_key_warned = true
            vim.schedule(function()
              vim.notify(
                string.format(
                  "pair.nvim: %s is already mapped in insert mode; leaving it alone. "
                    .. "Set ui.ghost.accept_key / accept_line_key to another key, or false.",
                  key
                ),
                vim.log.levels.WARN
              )
            end)
          end
        else
          vim.keymap.set("i", key, function()
            if ghost.visible() then
              binding.fn()
              return ""
            end
            return vim.api.nvim_replace_termcodes(key, true, true, true)
          end, { expr = true, silent = true, desc = binding.desc })
        end
      end
    end
  end

  map(km.focus, function()
    ui.focus()
  end, "pair: focus the suggestion panel")
  map(km.focus_quality, function()
    ui.focus("quality")
  end, "pair: focus the code-quality panel")
  map(km.apply_current, function()
    M.apply_current()
  end, "pair: apply the fix on this line")
  map(km.apply_all, function()
    M.apply_all()
  end, "pair: apply every fix in this buffer")
  map(km.next, function()
    ui.move(1)
  end, "pair: select next suggestion")
  map(km.prev, function()
    ui.move(-1)
  end, "pair: select previous suggestion")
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

  -- Pick up buffers that were already open when setup ran - with lazy loading
  -- that is the normal case, not the exception.
  vim.schedule(function()
    for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
      if vim.api.nvim_buf_is_loaded(bufnr) then
        M.attach(bufnr)
      end
    end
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
  require("pair.chat").dispose()
  M._running = false
end

---@return boolean
function M.is_running()
  return M._running
end

M.diagnostic_namespace = DIAG_NS

return M
