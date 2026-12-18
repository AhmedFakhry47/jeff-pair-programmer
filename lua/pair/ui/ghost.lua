---Inline completion preview at the cursor (ISS-032).
---
---The panel is right for findings - they refer to lines elsewhere and a list
---is the correct shape. It is wrong for a completion, which belongs exactly
---where the cursor is. Reading a proposal a third of a screen away from the
---code it continues is why live completion did not feel live even once it was
---fast.
---
---The panel keeps listing the same completion. One source of truth, two
---surfaces.
local config = require("pair.config")

local M = {}

M._ns = vim.api.nvim_create_namespace("pair_ghost")

---@class pair.GhostState
---@field bufnr integer|nil
---@field suggestion table|nil
---@field lnum integer|nil 1-indexed line the ghost is anchored to
---@field selected integer 1-based index into the CONTENT lines being previewed
M.state = { bufnr = nil, suggestion = nil, lnum = nil, selected = 1 }

---@return boolean
function M.enabled()
  local cfg = config.get().ui or {}
  local ghost = cfg.ghost or {}
  if ghost.enabled == false then
    return false
  end
  -- Pointless without a model: rule findings have no text to preview inline.
  return config.get().local_llm.enabled == true
end

---@return boolean
function M.visible()
  return M.state.suggestion ~= nil
    and M.state.bufnr ~= nil
    and vim.api.nvim_buf_is_valid(M.state.bufnr)
    and #vim.api.nvim_buf_get_extmarks(M.state.bufnr, M._ns, 0, -1, {}) > 0
end

---Remove the ghost, if any.
function M.clear()
  local bufnr = M.state.bufnr
  if bufnr and vim.api.nvim_buf_is_valid(bufnr) then
    vim.api.nvim_buf_clear_namespace(bufnr, M._ns, 0, -1)
  end
  M.state.bufnr = nil
  M.state.suggestion = nil
  M.state.lnum = nil
  M.state.selected = 1
end

---Render a completion at the cursor.
---@param bufnr integer
---@param suggestion table
---@return boolean shown
function M.show(bufnr, suggestion)
  if not M.enabled() then
    return false
  end
  if not (suggestion and suggestion.fix and suggestion.fix.replacement) then
    return false
  end
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return false
  end

  local lines = suggestion.fix.replacement
  local lnum = suggestion.fix.start_lnum
  if lnum == nil or lnum > vim.api.nvim_buf_line_count(bufnr) then
    return false
  end

  -- Re-rendering the SAME suggestion keeps the highlight where the user put
  -- it; a different suggestion starts again at its first line. clear() resets
  -- the selection, so this has to be captured before it runs.
  local same_suggestion = M.state.suggestion == suggestion
  local previous_selection = M.state.selected or 1

  M.clear()
  M.state.selected = same_suggestion and previous_selection or 1

  local cfg = (config.get().ui or {}).ghost or {}
  local hl = cfg.highlight or "Comment"
  local selected_hl = cfg.selected_highlight or "CursorLine"

  -- Which content line is highlighted. Everything above it comes with it when
  -- accepted, so the highlight marks "take down to here".
  local content_total = 0
  for _, line in ipairs(lines) do
    if line:gsub("%s+$", "") ~= "" then
      content_total = content_total + 1
    end
  end
  M.state.selected = math.max(1, math.min(M.state.selected or 1, math.max(1, content_total)))
  local selected = M.state.selected

  -- A leading blank means "start on the next line". It is a positioning
  -- instruction, not content: drawing it adds an empty row to the preview that
  -- the user cannot accept and did not ask for.
  local inline = lines[1]
  local rest_from = 2
  if inline == nil or inline:gsub("%s+$", "") == "" then
    inline = nil
    rest_from = 1
    while rest_from <= #lines and (lines[rest_from] or ""):gsub("%s+$", "") == "" do
      rest_from = rest_from + 1
    end
  end

  -- Count content lines as we go, so the highlight tracks the same unit the
  -- accept uses.
  local seen = 0
  if inline then
    seen = 1
  end

  local virt_lines = {}
  for index = rest_from, #lines do
    local line = lines[index]
    local is_content = line:gsub("%s+$", "") ~= ""
    if is_content then
      seen = seen + 1
    end
    -- Highlight only. A marker prefix would make the preview differ from the
    -- text that gets inserted, which is the property that makes the preview
    -- trustworthy.
    local within = is_content and seen <= selected
    table.insert(virt_lines, { { line, within and selected_hl or hl } })
  end

  local ok = pcall(vim.api.nvim_buf_set_extmark, bufnr, M._ns, lnum - 1, suggestion.fix.start_col or 0, {
    virt_text = inline and { { inline, (selected >= 1) and selected_hl or hl } } or nil,
    virt_text_pos = inline and "inline" or nil,
    virt_lines = #virt_lines > 0 and virt_lines or nil,
    hl_mode = "combine",
    priority = 100,
  })

  if not ok then
    return false
  end

  M.state.bufnr = bufnr
  M.state.suggestion = suggestion
  M.state.lnum = lnum
  return true
end

---Move the highlight through the proposed block (ISS-037).
---
---Taking "the line I am looking at" means taking everything down to it: the
---lines are sequential code and line five without lines one to four is not
---something that can be inserted.
---@param delta integer
---@return boolean moved
function M.select(delta)
  if not M.visible() then
    return false
  end

  local lines = M.state.suggestion.fix.replacement or {}
  local content_total = 0
  for _, line in ipairs(lines) do
    if line:gsub("%s+$", "") ~= "" then
      content_total = content_total + 1
    end
  end

  local target = math.max(1, math.min((M.state.selected or 1) + delta, content_total))
  if target == M.state.selected then
    return false
  end

  M.state.selected = target
  M.show(M.state.bufnr, M.state.suggestion)
  return true
end

---How many content lines are currently highlighted for acceptance.
---@return integer
function M.selected_count()
  return M.state.selected or 1
end

---Apply everything down to the highlighted line (ISS-037).
---@return boolean applied
function M.accept_selected()
  if not M.visible() then
    return false
  end

  local bufnr = M.state.bufnr
  local suggestion = M.state.suggestion
  local count = M.state.selected or 1
  M.clear()

  local remainder, err = require("pair.core.agent").apply_lines(bufnr, suggestion, count)
  if err then
    vim.notify("pair.nvim: could not apply: " .. tostring(err), vim.log.levels.WARN)
    return false
  end

  if remainder then
    M.state.selected = 1
    M.show(bufnr, remainder)
  end
  return true
end

---Apply one line of what is displayed, and re-render the rest (ISS-035).
---
---A 3B model is often right for the first two lines and wrong after that.
---All-or-nothing makes a half-good suggestion a chore: take ten lines and
---delete seven, or reject and retype the part that was correct.
---
---No model request is made while walking a block - the remaining lines are
---already in hand.
---@return boolean applied
function M.accept_line()
  if not M.visible() then
    return false
  end

  local bufnr = M.state.bufnr
  local suggestion = M.state.suggestion
  M.clear()

  local remainder, err = require("pair.core.agent").apply_first_line(bufnr, suggestion)
  if err then
    vim.notify("pair.nvim: could not apply line: " .. tostring(err), vim.log.levels.WARN)
    return false
  end

  if remainder then
    M.show(bufnr, remainder)
  end
  return true
end

---Apply what is displayed.
---@return boolean applied
function M.accept()
  if not M.visible() then
    return false
  end

  local bufnr = M.state.bufnr
  local suggestion = M.state.suggestion
  M.clear()

  local agent = require("pair.core.agent")
  local applied, err = agent.apply_fix(bufnr, suggestion.fix)
  if not applied then
    vim.notify("pair.nvim: could not apply completion: " .. tostring(err), vim.log.levels.WARN)
    return false
  end

  -- Same bookkeeping as accepting from the panel, so the ranker learns from
  -- inline accepts too rather than seeing them as suggestions that vanished.
  local state = require("pair.core.state_manager")
  local feedback = require("pair.core.feedback")
  pcall(state.accept_suggestion, bufnr, suggestion)
  pcall(feedback.record, suggestion, "accepted", { source = "ghost" })

  -- Put the cursor after what was inserted, which is where typing continues.
  local lines = suggestion.fix.replacement
  local last = suggestion.fix.start_lnum + math.max(0, #lines - 1)
  local text = lines[#lines] or ""
  local col = (#lines == 1) and ((suggestion.fix.start_col or 0) + #text) or #text
  pcall(vim.api.nvim_win_set_cursor, 0, { math.min(last, vim.api.nvim_buf_line_count(bufnr)), col })

  return true
end

return M
