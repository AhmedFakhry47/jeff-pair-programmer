-- UI Rendering Engine.
--
-- Renders suggestions into a dedicated scratch float. Previously this module
-- opened a window over buffer `0` (the user's own buffer), passed float
-- dimensions to APIs requiring integers, and called `nvim_buf_set_lines` with
-- a *window* handle. All three are fixed; the panel now owns its own
-- throwaway buffer and is created lazily on first render.

local config = require("pair.config")

local M = {}

M.state = {
  buf = nil,
  win = nil,
  source_bufnr = nil,
  suggestions = {},
  cursor = 1,
  -- ISS-036: the second pane. nil in the single-pane layout.
  quality_buf = nil,
  quality_win = nil,
  quality_suggestions = {},
  -- Which pane the selection and the apply keys act on. Split in two meant
  -- the quality pane could be read but not used: nothing selected in it and
  -- nothing could be applied from it.
  active_pane = "suggestions",
}

---The list the selection currently refers to.
---
---Falls back to whichever pane has something in it, so `<leader>aa` on a file
---with findings and no completion still has a target.
---@return table[] list
---@return string pane
function M.active_list()
  if not M.state.quality_suggestions or #M.state.quality_suggestions == 0 then
    return M.state.suggestions, "suggestions"
  end
  if #M.state.suggestions == 0 then
    return M.state.quality_suggestions, "quality"
  end
  if M.state.active_pane == "quality" then
    return M.state.quality_suggestions, "quality"
  end
  return M.state.suggestions, "suggestions"
end

local NS = vim.api.nvim_create_namespace("pair_panel")

local SEVERITY_HL = {
  error = "DiagnosticError",
  warning = "DiagnosticWarn",
  info = "DiagnosticInfo",
  hint = "DiagnosticHint",
}

-- Characters that are not plain ASCII render as "?" in fonts that lack them,
-- so they are opt-in. The information is identical either way.
local GLYPH_SETS = {
  ascii = { ellipsis = "...", separator = " | " },
  unicode = { ellipsis = "…", separator = " · " },
}

---@return table
local function glyphs()
  return GLYPH_SETS[config.get().ui.glyphs] or GLYPH_SETS.ascii
end

local SEVERITY_ICON = {
  error = "E",
  warning = "W",
  info = "I",
  hint = "H",
}

---@param options table|nil
function M.setup(options)
  -- Deliberately does not open any window: panels are created on demand.
  M.state.suggestions = {}
  M.state.cursor = 1
  M.options = options or config.get().ui
end

---@return boolean
function M.is_open()
  return M.state.win ~= nil and vim.api.nvim_win_is_valid(M.state.win)
end

local function ensure_buffer()
  if M.state.buf and vim.api.nvim_buf_is_valid(M.state.buf) then
    return M.state.buf
  end

  -- listed = false, scratch = true: never appears in :ls, never prompts to save.
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_set_option_value("bufhidden", "hide", { buf = buf })
  vim.api.nvim_set_option_value("filetype", "pair-panel", { buf = buf })
  vim.api.nvim_buf_set_name(buf, "pair://suggestions")
  M.state.buf = buf
  M.apply_panel_keymaps(buf)
  return buf
end

---Resolve geometry as integers. `nvim_open_win` rejects floats.
---@return table
---Geometry for one pane (ISS-036).
---
---Both panes come from here so they cannot drift apart on resize. In the
---two-pane layout the suggestion pane sits on top, short, because it holds one
---completion; the quality pane takes the rest, because a file can deserve any
---number of findings.
---@param pane string "suggestions" | "quality" | "single"
---@return table
local function geometry(pane)
  local ui = config.get().ui
  local total_cols = vim.o.columns
  local width = ui.width <= 1 and math.floor(total_cols * ui.width) or math.floor(ui.width)
  width = math.max(20, math.min(width, total_cols - 2))

  local available = math.max(6, vim.o.lines - 4)
  local height = math.max(3, math.min(math.floor(ui.height), available))
  local col = ui.position == "left" and 0 or (total_cols - width)

  local row, title = 1, " pair "

  if pane == "suggestions" or pane == "quality" then
    -- Borders cost a row each, so the split accounts for two of them.
    local suggestion_height = math.max(3, math.min(ui.suggestion_height or 8, math.floor(available / 2)))

    -- The quality pane fills what is left unless given an explicit height.
    -- Both are clamped so the pair always fits the window, however the user
    -- sets them: a configured height that pushes a pane off screen is worse
    -- than one that is politely ignored.
    local remaining = math.max(3, available - suggestion_height - 3)
    local quality_height = remaining
    if ui.quality_height then
      quality_height = math.max(3, math.min(math.floor(ui.quality_height), remaining))
    end

    if pane == "suggestions" then
      height = suggestion_height
      title = " suggestions "
    else
      row = 1 + suggestion_height + 2
      height = quality_height
      title = " code quality "
    end
  end

  return {
    relative = "editor",
    row = row,
    col = math.max(0, col),
    width = width,
    height = height,
    style = "minimal",
    border = ui.border,
    title = title,
    title_pos = "center",
    zindex = 50,
  }
end

---@return boolean
local function two_pane()
  return (config.get().ui.layout or "single") == "split"
end

---Split suggestions by what they are, not by how confident they are.
---@param suggestions table[]
---@return table[] completions
---@return table[] findings
local function partition(suggestions)
  local completions, findings = {}, {}
  for _, s in ipairs(suggestions or {}) do
    if s.category == "completion" then
      table.insert(completions, s)
    else
      table.insert(findings, s)
    end
  end
  return completions, findings
end

---The quality pane's buffer, created on demand.
---@return integer
local function ensure_quality_buffer()
  if M.state.quality_buf and vim.api.nvim_buf_is_valid(M.state.quality_buf) then
    return M.state.quality_buf
  end
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_set_option_value("bufhidden", "hide", { buf = buf })
  vim.api.nvim_set_option_value("filetype", "pair", { buf = buf })
  vim.api.nvim_buf_set_name(buf, "pair://quality")
  M.state.quality_buf = buf
  return buf
end

---@return boolean
function M.quality_is_open()
  return M.state.quality_win ~= nil and vim.api.nvim_win_is_valid(M.state.quality_win)
end

---Open the panel without stealing focus.
function M.open()
  local buf = ensure_buffer()
  local pane = two_pane() and "suggestions" or "single"

  if M.is_open() then
    vim.api.nvim_win_set_config(M.state.win, geometry(pane))
  else
    -- enter = false: the user keeps the cursor in their code.
    M.state.origin_win = vim.api.nvim_get_current_win()
    local win = vim.api.nvim_open_win(buf, false, geometry(pane))
    vim.api.nvim_set_option_value("wrap", false, { win = win })
    vim.api.nvim_set_option_value("cursorline", true, { win = win })
    vim.api.nvim_set_option_value("winblend", config.get().ui.winblend or 0, { win = win })
    M.state.win = win
  end

  if two_pane() then
    local qbuf = ensure_quality_buffer()
    if M.quality_is_open() then
      vim.api.nvim_win_set_config(M.state.quality_win, geometry("quality"))
    else
      local qwin = vim.api.nvim_open_win(qbuf, false, geometry("quality"))
      vim.api.nvim_set_option_value("wrap", false, { win = qwin })
      vim.api.nvim_set_option_value("cursorline", false, { win = qwin })
      vim.api.nvim_set_option_value("winblend", config.get().ui.winblend or 0, { win = qwin })
      M.state.quality_win = qwin
      M.apply_panel_keymaps(qbuf)
    end
  elseif M.quality_is_open() then
    -- Switched back to one pane: the second must not be orphaned on screen.
    pcall(vim.api.nvim_win_close, M.state.quality_win, true)
    M.state.quality_win = nil
  end

  return M.state.win
end

function M.close()
  if M.quality_is_open() then
    pcall(vim.api.nvim_win_close, M.state.quality_win, true)
  end
  M.state.quality_win = nil

  if M.is_open() then
    pcall(vim.api.nvim_win_close, M.state.win, true)
  end
  M.state.win = nil
end

function M.toggle()
  if M.is_open() then
    M.close()
  else
    M.open()
    M.render()
  end
end

---Build the panel lines plus highlight instructions.
---@param suggestions table[]
---@return string[] lines
---@return table[] highlights {line=0-indexed, hl=string}
---Truncate to a display width, multibyte-safe, marking the cut with an
---ellipsis so it is obvious that text is missing.
---@param text string
---@param width integer
---@return string
local function fit(text, width)
  if width <= 1 then
    return ""
  end
  if vim.fn.strdisplaywidth(text) <= width then
    return text
  end

  local ellipsis = glyphs().ellipsis
  -- strcharpart works in characters, so step back until the *display* width
  -- fits; CJK and emoji are two cells wide.
  local chars = vim.fn.strchars(text)
  while chars > 0 do
    local candidate = vim.fn.strcharpart(text, 0, chars) .. ellipsis
    if vim.fn.strdisplaywidth(candidate) <= width then
      return candidate
    end
    chars = chars - 1
  end
  return ellipsis
end

---Build the footer, degrading to shorter forms rather than being cut off.
---The keybinding hint is the one line a new user cannot afford to lose.
---@param any_fix boolean
---@param width integer
---@return string
local function build_footer(any_fix, width)
  local km = config.get().keymaps.panel
  local action = any_fix and "apply" or "go to"

  local variants = {
    string.format(
      "  %s %s  %s dismiss  %s/%s move  %s close",
      km.accept,
      action,
      km.reject,
      km.next,
      km.prev,
      km.close
    ),
    string.format("  %s %s  %s drop  %s%s move  %s close", km.accept, action, km.reject, km.next, km.prev, km.close),
    string.format("  %s %s  %s drop  %s%s  %s close", km.accept, action, km.reject, km.next, km.prev, km.close),
    string.format("%s %s %s drop %s%s %s quit", km.accept, action, km.reject, km.next, km.prev, km.close),
    string.format("%s=%s %s=drop %s=quit", km.accept, action, km.reject, km.close),
  }

  for _, variant in ipairs(variants) do
    if vim.fn.strdisplaywidth(variant) <= width then
      return variant
    end
  end

  return fit(variants[#variants], width)
end

---@param suggestions table[]
---@param width integer usable text width inside the border
---@return string[] lines
---@return table[] highlights
local function build_lines(suggestions, width)
  local lines, highlights = {}, {}

  local function push(text, hl)
    table.insert(lines, fit(text, width))
    if hl then
      table.insert(highlights, { line = #lines - 1, hl = hl })
    end
  end

  if #suggestions == 0 then
    return { "", fit("  No suggestions. Keep going.", width), "" }, {}
  end

  local any_fix = false

  for i, s in ipairs(suggestions) do
    local marker = (i == M.state.cursor) and ">" or " "
    -- A star marks suggestions that can actually be applied; the rest are
    -- navigate-only, and the footer must not promise otherwise (ISS-013).
    local fixable = s.fix and "*" or " "
    if s.fix then
      any_fix = true
    end

    push(
      string.format("%s%s[%s] %s", marker, fixable, SEVERITY_ICON[s.severity] or "I", s.title),
      SEVERITY_HL[s.severity] or "DiagnosticInfo"
    )

    -- Metadata on its own line so a long title can never truncate away the
    -- rule id or the confidence - which is what happened before.
    local sep = glyphs().separator
    local meta =
      string.format("      %s%s%d%%%sline %d", s.rule, sep, math.floor((s.confidence or 0) * 100), sep, s.lnum)
    if s.provider and s.provider ~= "rules" then
      meta = meta .. sep .. s.provider
    end
    push(meta, "NonText")

    -- A multi-line completion must be visible before it is applied: showing
    -- only the first line meant the rest was invisible until insertion.
    local block = s.fix and s.fix.kind == "insert_lines" and s.fix.replacement
    if block and #block > 1 then
      local cap = config.get().ui.preview_lines or 10
      for index = 1, math.min(#block, cap) do
        push("      | " .. block[index], "String")
      end
      if #block > cap then
        push(string.format("      | ... %d more line(s)", #block - cap), "NonText")
      end
    elseif s.text and s.text ~= "" then
      push("      " .. s.text, "Comment")
    end

    if s.reason and s.reason ~= "" then
      push("      -> " .. s.reason, "Comment")
    end

    table.insert(lines, "")
  end

  table.insert(lines, build_footer(any_fix, width))
  table.insert(highlights, { line = #lines - 1, hl = "NonText" })

  return lines, highlights
end

---Redraw the panel contents from `M.state.suggestions`.
---Paint one pane.
---@param buf integer
---@param win integer|nil
---@param suggestions table[]
---@param pane string
local function paint(buf, win, suggestions, pane)
  local width = geometry(pane).width
  if win and vim.api.nvim_win_is_valid(win) then
    width = vim.api.nvim_win_get_width(win)
  end

  local lines, highlights = build_lines(suggestions, width)

  vim.api.nvim_set_option_value("modifiable", true, { buf = buf })
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.api.nvim_set_option_value("modifiable", false, { buf = buf })

  vim.api.nvim_buf_clear_namespace(buf, NS, 0, -1)
  for _, h in ipairs(highlights) do
    -- nvim_buf_set_extmark is the non-deprecated path for highlighting.
    pcall(vim.api.nvim_buf_set_extmark, buf, NS, h.line, 0, {
      end_row = h.line,
      end_col = #(lines[h.line + 1] or ""),
      hl_group = h.hl,
    })
  end
end

function M.render()
  if two_pane() then
    local _, active = M.active_list()
    -- The cursor marker belongs in the pane that owns the selection; showing
    -- it in both would claim two selections exist.
    local saved = M.state.cursor
    M.state.cursor = (active == "suggestions") and saved or -1
    paint(ensure_buffer(), M.state.win, M.state.suggestions, "suggestions")
    M.state.cursor = (active == "quality") and saved or -1
    paint(ensure_quality_buffer(), M.state.quality_win, M.state.quality_suggestions, "quality")
    M.state.cursor = saved
    return
  end

  paint(ensure_buffer(), M.state.win, M.state.suggestions, "single")
end

---Show a suggestion list for a source buffer.
---@param suggestions table[]
---@param source_bufnr integer|nil
function M.show_recommendations(suggestions, source_bufnr)
  local previous = M.state.suggestions or {}

  -- Two panes means two lists. The selection, and therefore the apply keys,
  -- follow the suggestion pane; the quality pane is a report.
  if two_pane() then
    local completions, findings = partition(suggestions)
    M.state.suggestions = completions
    M.state.quality_suggestions = findings
  else
    M.state.suggestions = suggestions or {}
    M.state.quality_suggestions = {}
  end

  M.state.source_bufnr = source_bufnr
  M.state.cursor = math.min(M.state.cursor, math.max(1, #M.state.suggestions))

  -- On a fresh list, start on something `accept` can actually act on.
  -- Completions sort last, so a default of 1 landed on an advisory rule with no
  -- fix: pressing apply jumped to a line instead of inserting the code, which
  -- reads as "apply is broken". Only on a fresh list, so it never fights a
  -- selection the user made.
  if #previous == 0 and #M.state.suggestions > 0 then
    for index, suggestion in ipairs(M.state.suggestions) do
      if suggestion.fix then
        M.state.cursor = index
        break
      end
    end
  end

  -- "Nothing to show" means both panes are empty. In the split layout a file
  -- can have six findings and no completion, and returning here left
  -- auto_open unreached - so the panel never appeared on exactly the files
  -- with the most to say.
  if #M.state.suggestions == 0 and #M.state.quality_suggestions == 0 then
    if M.is_open() then
      M.render()
    end
    return
  end

  if config.get().ui.auto_open or M.is_open() then
    M.open()
    M.render()
  end
end

-- Alias kept for the documented API.
M.show_recommendation = M.show_recommendations

---@return table|nil
function M.current_suggestion()
  local list = M.active_list()
  return list[M.state.cursor]
end

---@param delta integer
function M.move(delta)
  local list = M.active_list()
  local count = #list
  if count == 0 then
    return
  end
  M.state.cursor = math.max(1, math.min(count, M.state.cursor + delta))
  M.render()
end

---Jump the *source* window to the line a suggestion refers to.
---@param suggestion table|nil
function M.goto_suggestion(suggestion)
  suggestion = suggestion or M.current_suggestion()
  if not suggestion or not M.state.source_bufnr then
    return
  end

  for _, win in ipairs(vim.api.nvim_list_wins()) do
    if vim.api.nvim_win_get_buf(win) == M.state.source_bufnr then
      local line_count = vim.api.nvim_buf_line_count(M.state.source_bufnr)
      vim.api.nvim_win_set_cursor(win, { math.min(suggestion.lnum, line_count), 0 })
      vim.api.nvim_set_current_win(win)
      return
    end
  end
end

---Remove a suggestion from the panel (after accept/reject).
---@param index integer
function M.remove(index)
  local list = M.active_list()
  table.remove(list, index)
  if M.state.cursor > #list then
    M.state.cursor = math.max(1, #list)
  end
  M.render()
end

---Buffer-local keymaps. Nothing is mapped globally, so `j`/`k` keep working
---everywhere except inside this scratch panel.
---@param buf integer
function M.apply_panel_keymaps(buf)
  local km = config.get().keymaps.panel
  local agent = function()
    return require("pair.core.agent")
  end

  local function map(lhs, fn, desc)
    if lhs and lhs ~= false then
      vim.keymap.set("n", lhs, fn, { buffer = buf, nowait = true, silent = true, desc = desc })
    end
  end

  map(km.next, function()
    M.move(1)
  end, "pair: next suggestion")
  map(km.prev, function()
    M.move(-1)
  end, "pair: previous suggestion")
  map(km.accept, function()
    agent().accept()
  end, "pair: accept suggestion")
  map(km.reject, function()
    agent().reject()
  end, "pair: reject suggestion")
  -- Resize from inside the pane you are looking at. The pane that has focus
  -- is the one being adjusted, which is the only mapping that needs no
  -- explanation.
  map("+", function()
    M.resize(M.state.active_pane == "quality" and "quality" or "suggestions", "+2")
  end, "pair: taller")
  map("-", function()
    M.resize(M.state.active_pane == "quality" and "quality" or "suggestions", "-2")
  end, "pair: shorter")
  map(">", function()
    M.resize("width", config.get().ui.width <= 1 and "+0.05" or "+5")
  end, "pair: wider")
  map("<", function()
    M.resize("width", config.get().ui.width <= 1 and "-0.05" or "-5")
  end, "pair: narrower")

  -- Closing from inside the panel must hand the cursor back, or focus is
  -- stranded in a float that no longer exists.
  map(km.close, function()
    local inside = M.is_open() and vim.api.nvim_get_current_win() == M.state.win
    M.close()
    if inside then
      M.unfocus()
    end
  end, "pair: close panel")
  map("<Esc>", function()
    local inside = M.is_open() and vim.api.nvim_get_current_win() == M.state.win
    if inside then
      M.unfocus()
      return
    end
    M.close()
  end, "pair: leave the panel")
end

---Move the cursor into the panel (ISS-033).
---
---The panel's own keymaps - <CR>, x, j, k, q - were unreachable: it opens with
---enter = false and nothing ever focused it afterwards, so the footer listed
---four keys that could not be pressed.
---@return boolean focused
function M.focus(pane)
  -- Default to whichever pane has content, preferring the one with an action
  -- attached. Refusing because the SUGGESTION pane was empty left the quality
  -- pane unreachable on a file with findings and no completion.
  if pane == nil then
    pane = (#M.state.suggestions > 0) and "suggestions" or "quality"
  end

  local list = (pane == "quality") and M.state.quality_suggestions or M.state.suggestions
  if not list or #list == 0 then
    vim.notify("pair.nvim: no suggestions to review", vim.log.levels.INFO)
    return false
  end

  M.state.active_pane = pane
  M.state.cursor = math.min(M.state.cursor, #list)

  if not M.is_open() then
    M.open()
    M.render()
  end

  if not M.is_open() then
    return false
  end

  -- Record the window we came from here as well as in open(): the panel may
  -- have been opened from a different window than the one in use now.
  M.state.origin_win = vim.api.nvim_get_current_win()
  local target = (pane == "quality") and M.state.quality_win or M.state.win
  if not (target and vim.api.nvim_win_is_valid(target)) then
    target = M.state.win
  end
  vim.api.nvim_set_current_win(target)
  M.render()
  return true
end

---Return the cursor to the window the user came from.
---@return boolean restored
function M.unfocus()
  local origin = M.state.origin_win
  if origin and vim.api.nvim_win_is_valid(origin) and origin ~= M.state.win then
    vim.api.nvim_set_current_win(origin)
    return true
  end

  -- The origin window is gone; fall back to any window showing the source
  -- buffer rather than leaving the cursor stranded in a float.
  if M.state.source_bufnr then
    for _, win in ipairs(vim.api.nvim_list_wins()) do
      if vim.api.nvim_win_get_buf(win) == M.state.source_bufnr and win ~= M.state.win then
        vim.api.nvim_set_current_win(win)
        return true
      end
    end
  end
  return false
end

---Adjust the panel without restarting (ISS-039).
---
---Session-only: this changes the running configuration, not the file. A tool
---that edits someone's config behind their back is a tool they stop trusting,
---and the numbers you want are the ones you found by trying, so `:PairResize
---show` prints them back as a snippet to paste.
---@param what string "width" | "suggestions" | "quality" | "height"
---@param value number|string absolute, or "+2" / "-2" to step
---@return boolean changed
function M.resize(what, value)
  local ui = config.get().ui

  local current = ({
    width = ui.width,
    suggestions = ui.suggestion_height or 8,
    quality = ui.quality_height,
    height = ui.height,
  })[what]

  if current == nil and what == "quality" then
    -- Unset means "fill the rest"; stepping from there starts at what is
    -- currently on screen rather than from nothing.
    current = M.quality_is_open() and vim.api.nvim_win_get_config(M.state.quality_win).height or 10
  end

  if current == nil then
    vim.notify("pair.nvim: resize what? width | suggestions | quality | height", vim.log.levels.WARN)
    return false
  end

  local target
  if type(value) == "string" and value:match("^[+-]") then
    target = current + tonumber(value)
  else
    target = tonumber(value)
  end

  if target == nil then
    vim.notify("pair.nvim: resize needs a number, or +n / -n", vim.log.levels.WARN)
    return false
  end

  if what == "width" then
    -- A fraction below 1 stays a fraction; anything else is columns.
    ui.width = (target <= 1) and math.max(0.1, math.min(1.0, target)) or math.max(20, target)
  elseif what == "suggestions" then
    ui.suggestion_height = math.max(3, math.floor(target))
  elseif what == "quality" then
    ui.quality_height = math.max(3, math.floor(target))
  elseif what == "height" then
    ui.height = math.max(3, math.floor(target))
  end

  if M.is_open() then
    M.open()
    M.render()
  end
  return true
end

---The current geometry, and the same thing as a config snippet.
---@return string[]
function M.geometry_report()
  local ui = config.get().ui
  return {
    string.format(
      "pair.nvim: layout=%s width=%s suggestions=%s quality=%s",
      ui.layout,
      tostring(ui.width),
      tostring(ui.suggestion_height),
      tostring(ui.quality_height or "fill")
    ),
    "to keep it, put this in your spec:",
    "  ui = {",
    string.format("    layout = %q,", ui.layout),
    string.format("    width = %s,", tostring(ui.width)),
    string.format("    suggestion_height = %s,", tostring(ui.suggestion_height)),
    ui.quality_height and string.format("    quality_height = %s,", tostring(ui.quality_height))
      or "    -- quality_height unset: fills the rest",
    "  },",
  }
end

---Tear everything down (plugin unload / VimLeavePre).
function M.dispose()
  M.close()
  if M.state.buf and vim.api.nvim_buf_is_valid(M.state.buf) then
    pcall(vim.api.nvim_buf_delete, M.state.buf, { force = true })
  end
  if M.state.quality_buf and vim.api.nvim_buf_is_valid(M.state.quality_buf) then
    pcall(vim.api.nvim_buf_delete, M.state.quality_buf, { force = true })
  end
  M.state.buf = nil
  M.state.quality_buf = nil
  M.state.suggestions = {}
  M.state.quality_suggestions = {}
  M.state.cursor = 1
end

return M
