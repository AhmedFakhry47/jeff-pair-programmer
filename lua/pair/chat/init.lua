-- Chat buffer (ISS-024).
--
-- A scratch buffer the user can type questions into. Never touches the source
-- buffer; the only thing it writes is its own `pair://chat` scratch buffer.

local config = require("pair.config")
local provider = require("pair.providers.chat")
local context_builder = require("pair.core.context_builder")

local M = {}

M.state = {
  buf = nil,
  win = nil,
  source_bufnr = nil,
  messages = {}, -- {{role, content}, ...}
  streaming = false,
  input_start = nil, -- line index (0-based) where the user's input begins
}

-- ASCII by default for the same reason as the panel: an unsupported glyph
-- shows up as "?" and looks broken.
local function prompt_marker()
  return config.get().ui.glyphs == "unicode" and "❯ " or "> "
end

---@return string
local function system_prompt(bufnr)
  local language = bufnr and context_builder.detect_language(bufnr) or "unknown"
  local window = ""

  if bufnr and vim.api.nvim_buf_is_valid(bufnr) then
    local cursor = context_builder.get_cursor(bufnr)
    local captured = context_builder.capture_window(bufnr, cursor)
    window = table.concat(captured.lines, "\n")
  end

  return table.concat({
    "You are a concise pair programmer embedded in Neovim.",
    "Answer questions about the code directly. Prefer short answers.",
    "When you suggest a change, show only the relevant lines, not the whole file.",
    "",
    string.format("Language: %s", language),
    "Code around the cursor:",
    "```" .. language,
    window,
    "```",
  }, "\n")
end

local function ensure_buffer()
  if M.state.buf and vim.api.nvim_buf_is_valid(M.state.buf) then
    return M.state.buf
  end

  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_set_option_value("bufhidden", "hide", { buf = buf })
  vim.api.nvim_set_option_value("filetype", "markdown", { buf = buf })
  vim.api.nvim_buf_set_name(buf, "pair://chat")
  M.state.buf = buf
  M.apply_keymaps(buf)
  return buf
end

---@param lines string[]
local function append(lines)
  local buf = ensure_buffer()
  local count = vim.api.nvim_buf_line_count(buf)
  local first = vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1]

  -- An empty scratch buffer still reports one (blank) line; overwrite it.
  if count == 1 and (first == nil or first == "") then
    vim.api.nvim_buf_set_lines(buf, 0, 1, false, lines)
  else
    vim.api.nvim_buf_set_lines(buf, count, count, false, lines)
  end

  if M.state.win and vim.api.nvim_win_is_valid(M.state.win) then
    vim.api.nvim_win_set_cursor(M.state.win, { vim.api.nvim_buf_line_count(buf), 0 })
  end
end

---Append text to the final line, creating lines on embedded newlines. Used to
---grow a streamed answer in place.
---@param text string
local function append_inline(text)
  local buf = ensure_buffer()
  local last_index = vim.api.nvim_buf_line_count(buf) - 1
  local last = vim.api.nvim_buf_get_lines(buf, last_index, last_index + 1, false)[1] or ""

  local parts = vim.split(last .. text, "\n", { plain = true })
  vim.api.nvim_buf_set_lines(buf, last_index, last_index + 1, false, parts)

  if M.state.win and vim.api.nvim_win_is_valid(M.state.win) then
    vim.api.nvim_win_set_cursor(M.state.win, { vim.api.nvim_buf_line_count(buf), 0 })
  end
end

---Write the prompt line the user types after.
local function write_prompt()
  append({ "", prompt_marker() })
  M.state.input_start = vim.api.nvim_buf_line_count(M.state.buf) - 1
end

---@return boolean
function M.is_open()
  return M.state.win ~= nil and vim.api.nvim_win_is_valid(M.state.win)
end

function M.open()
  local buf = ensure_buffer()

  if M.is_open() then
    vim.api.nvim_set_current_win(M.state.win)
    return M.state.win
  end

  local cfg = config.get().chat
  local total = vim.o.columns
  local width = cfg.width <= 1 and math.floor(total * cfg.width) or math.floor(cfg.width)
  width = math.max(40, math.min(width, total - 2))

  vim.cmd(string.format("%dvsplit", width))
  local win = vim.api.nvim_get_current_win()
  vim.api.nvim_win_set_buf(win, buf)
  vim.api.nvim_set_option_value("wrap", true, { win = win })
  vim.api.nvim_set_option_value("linebreak", true, { win = win })
  vim.api.nvim_set_option_value("number", false, { win = win })
  M.state.win = win

  if #M.state.messages == 0 then
    append({ "# pair chat", "", "Ask about the code. `<CR>` sends, `q` closes, `<C-c>` cancels." })
    write_prompt()
  end

  return win
end

function M.close()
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
  end
end

---Everything the user typed after the prompt marker.
---@return string
function M.read_input()
  local buf = ensure_buffer()
  if not M.state.input_start then
    return ""
  end

  local lines = vim.api.nvim_buf_get_lines(buf, M.state.input_start, -1, false)
  if #lines == 0 then
    return ""
  end

  lines[1] = lines[1]:gsub("^" .. vim.pesc(prompt_marker()), "")
  return (table.concat(lines, "\n"):gsub("^%s+", ""):gsub("%s+$", ""))
end

---Send the typed question (or `question` when given).
---@param question string|nil
---@param source_bufnr integer|nil
function M.send(question, source_bufnr)
  if M.state.streaming then
    vim.notify("pair.nvim: still answering - press <C-c> to cancel", vim.log.levels.WARN)
    return
  end

  question = question or M.read_input()
  if question == "" then
    return
  end

  M.state.source_bufnr = source_bufnr or M.state.source_bufnr

  -- First turn carries the code context.
  if #M.state.messages == 0 then
    table.insert(M.state.messages, { role = "system", content = system_prompt(M.state.source_bufnr) })
  end
  table.insert(M.state.messages, { role = "user", content = question })

  -- Replace the input line with the rendered question, then open the answer.
  local buf = ensure_buffer()
  if M.state.input_start then
    vim.api.nvim_buf_set_lines(buf, M.state.input_start, -1, false, { "**you**: " .. question })
  end
  append({ "", "**pair**: " })

  M.state.streaming = true
  local answer = {}

  provider.send(M.state.messages, function(chunk)
    table.insert(answer, chunk)
    append_inline(chunk)
  end, function(err)
    M.state.streaming = false

    if err then
      append({ "", "_error: " .. err .. "_" })
    else
      table.insert(M.state.messages, { role = "assistant", content = table.concat(answer) })
    end

    write_prompt()
  end)
end

function M.cancel()
  if not M.state.streaming then
    return
  end
  provider.cancel()
  M.state.streaming = false
  append({ "", "_cancelled_" })
  write_prompt()
end

function M.reset()
  M.state.messages = {}
  if M.state.buf and vim.api.nvim_buf_is_valid(M.state.buf) then
    vim.api.nvim_buf_set_lines(M.state.buf, 0, -1, false, {})
  end
  append({ "# pair chat", "" })
  write_prompt()
end

---Ask about a specific suggestion, routed from the suggestion panel.
---@param suggestion table
function M.ask_about_suggestion(suggestion)
  M.open()
  M.send(
    string.format(
      'Explain this finding and how to fix it:\n%s (%s) at line %d: "%s"\nReason given: %s',
      suggestion.title,
      suggestion.rule,
      suggestion.lnum,
      suggestion.text,
      suggestion.reason
    ),
    M.state.source_bufnr
  )
end

---@param buf integer
function M.apply_keymaps(buf)
  local function map(mode, lhs, fn, desc)
    vim.keymap.set(mode, lhs, fn, { buffer = buf, nowait = true, silent = true, desc = desc })
  end

  map("n", "<CR>", function()
    M.send()
  end, "pair: send question")
  map("i", "<C-s>", function()
    vim.cmd("stopinsert")
    M.send()
  end, "pair: send question")
  map("n", "q", function()
    M.close()
  end, "pair: close chat")
  map("n", "<C-c>", function()
    M.cancel()
  end, "pair: cancel answer")
  map("n", "<C-l>", function()
    M.reset()
  end, "pair: clear conversation")
end

function M.dispose()
  M.cancel()
  M.close()
  if M.state.buf and vim.api.nvim_buf_is_valid(M.state.buf) then
    pcall(vim.api.nvim_buf_delete, M.state.buf, { force = true })
  end
  M.state.buf = nil
  M.state.messages = {}
end

return M
