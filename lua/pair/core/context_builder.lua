-- Context Builder.
--
-- Captures the code context the recommendation engine reasons about.
-- Every function is dot-called and references the module table explicitly:
-- the previous version used `self` inside `.`-defined functions, which is nil.

local config = require("pair.config")

local uv = vim.uv

local M = {}

---Normalise a buffer handle. Throughout the Neovim API `0` means "the current
---buffer", so comparing or indexing it literally silently misbehaves. This is
---the same trap that hit state_manager (D-51); it is resolved here at every
---entry point rather than only where it was first noticed.
---@param bufnr integer|nil
---@return integer
local function resolve(bufnr)
  if bufnr == nil or bufnr == 0 then
    return vim.api.nvim_get_current_buf()
  end
  return bufnr
end

local EXT_TO_LANG = {
  js = "javascript",
  jsx = "javascriptreact",
  ts = "typescript",
  tsx = "typescriptreact",
  py = "python",
  go = "go",
  rs = "rust",
  rb = "ruby",
  java = "java",
  lua = "lua",
  html = "html",
  css = "css",
  scss = "scss",
}

---Resolve a language name for a buffer, preferring Neovim's own filetype.
---@param bufnr integer
---@return string
function M.detect_language(bufnr)
  bufnr = resolve(bufnr)
  local ft = vim.api.nvim_get_option_value("filetype", { buf = bufnr })
  if ft and ft ~= "" then
    return ft
  end

  local name = vim.api.nvim_buf_get_name(bufnr)
  local ext = name:match("%.([%w_]+)$")
  return (ext and EXT_TO_LANG[ext]) or "unknown"
end

-- Parsing is the expensive part of capture, so cache per buffer+changedtick.
local ts_cache = {}

-- Node types that count as "the thing I am currently writing", across the
-- grammars we support.
local ENCLOSING_TYPES = {
  function_declaration = true,
  function_definition = true,
  function_item = true,
  method_declaration = true,
  method_definition = true,
  arrow_function = true,
  function_expression = true,
  class_declaration = true,
  class_definition = true,
  struct_item = true,
  impl_item = true,
  table_constructor = true,
}

---Treesitter info for a buffer, including the smallest enclosing function or
---class around the cursor - which is what a prompt should contain (ISS-016).
---@param bufnr integer
---@param cursor table|nil {line=1-indexed, col=0-indexed}
---@return table|nil nil when no parser is available
function M.get_treesitter_info(bufnr, cursor)
  bufnr = resolve(bufnr)
  if not config.get().analysis.enable_treesitter then
    return nil
  end

  local tick = vim.api.nvim_buf_get_changedtick(bufnr)
  local cached = ts_cache[bufnr]
  if cached and cached.tick == tick and cached.cursor_line == (cursor and cursor.line) then
    return cached.info
  end

  local ok, parser = pcall(vim.treesitter.get_parser, bufnr)
  if not ok or not parser then
    return nil
  end

  local trees = parser:parse()
  local tree = trees and trees[1]
  if not tree then
    return nil
  end

  local info = {
    lang = parser:lang(),
    root_type = tree:root():type(),
    enclosing = nil,
  }

  if cursor then
    local got, node = pcall(vim.treesitter.get_node, {
      bufnr = bufnr,
      pos = { cursor.line - 1, cursor.col },
    })
    while got and node do
      if ENCLOSING_TYPES[node:type()] then
        local srow, _, erow, _ = node:range()
        info.enclosing = {
          type = node:type(),
          start_lnum = srow + 1,
          end_lnum = erow + 1,
        }
        break
      end
      node = node:parent()
    end
  end

  ts_cache[bufnr] = { tick = tick, cursor_line = cursor and cursor.line, info = info }
  return info
end

---Drop cached parses for a buffer (called on detach).
---@param bufnr integer
function M.forget(bufnr)
  ts_cache[bufnr] = nil
end

---Cursor position for the window currently displaying `bufnr` (or 0,0).
---@param bufnr integer
---@return table {line=1-indexed, col=0-indexed}
function M.get_cursor(bufnr)
  bufnr = resolve(bufnr)
  local win = vim.api.nvim_get_current_win()
  if vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_buf(win) == bufnr then
    local pos = vim.api.nvim_win_get_cursor(win)
    local line, col = pos[1], pos[2]

    -- In insert mode the cursor sits *between* characters, so the column is
    -- already the insertion point. In normal mode it sits *on* a character, and
    -- when that character is the last on the line the user almost always means
    -- "after it" - otherwise a completion request splits the final token and
    -- the model is asked to fill a gap that does not exist
    -- (`return json` | `.` instead of `return json.` | ``).
    if not vim.fn.mode():match("^i") then
      local text = vim.api.nvim_buf_get_lines(bufnr, line - 1, line, false)[1]
      if text and #text > 0 and col == #text - 1 then
        col = #text
      end
    end

    return { line = line, col = col }
  end
  return { line = 1, col = 0 }
end

---@param bufnr integer
---@return table
function M.capture_buffer(bufnr)
  bufnr = resolve(bufnr)
  local total = vim.api.nvim_buf_line_count(bufnr)
  local limit = config.get().analysis.max_lines

  return {
    bufnr = bufnr,
    line_count = total,
    truncated = total > limit,
    lines = vim.api.nvim_buf_get_lines(bufnr, 0, math.min(total, limit), false),
    cursor = M.get_cursor(bufnr),
    filetype = vim.api.nvim_get_option_value("filetype", { buf = bufnr }),
    modified = vim.api.nvim_get_option_value("modified", { buf = bufnr }),
  }
end

---@param bufnr integer
---@return table
function M.capture_file(bufnr)
  bufnr = resolve(bufnr)
  local name = vim.api.nvim_buf_get_name(bufnr)
  local path = name ~= "" and vim.fn.fnamemodify(name, ":p") or ""
  local size = path ~= "" and vim.fn.getfsize(path) or -1

  return {
    path = path,
    name = path ~= "" and vim.fn.fnamemodify(path, ":t") or "[No Name]",
    -- getfsize returns -1 for unreadable/unsaved files.
    size_bytes = size >= 0 and size or nil,
    lines = vim.api.nvim_buf_line_count(bufnr),
  }
end

---Walk upwards for a project marker. Bounded, and returns nil when not found.
---Uses `vim.fs`, not `isdirectory()` on file names (the old bug).
---@param start_path string|nil
---@return string|nil root
---@return string|nil marker that matched
function M.find_project_root(start_path)
  local markers = config.get().analysis.project_markers
  local from = start_path
  if not from or from == "" then
    local name = vim.api.nvim_buf_get_name(0)
    from = name ~= "" and vim.fn.fnamemodify(name, ":p:h") or uv.cwd()
  end

  local found = vim.fs.find(markers, { path = from, upward = true, limit = 1 })[1]
  if not found then
    return nil, nil
  end

  return vim.fs.dirname(found), vim.fs.basename(found)
end

---@param bufnr integer
---@return table
function M.capture_project(bufnr)
  bufnr = resolve(bufnr)
  local name = vim.api.nvim_buf_get_name(bufnr)
  local start = name ~= "" and vim.fn.fnamemodify(name, ":p:h") or nil
  local root, marker = M.find_project_root(start)

  -- `root` is consumed by the prompt builder to label the file relative to the
  -- project. Anything else gathered here had no consumer and was removed.
  return {
    root = root,
    marker = marker,
  }
end

---Cursor-centred slice of the buffer (ISS-016).
---
---`capture_buffer` returns the file from the top, which for a long file does
---not contain the line being edited. A prompt must always include the cursor,
---so take a window around it instead.
---@param bufnr integer
---@param cursor table {line=1-indexed, col=0-indexed}
---@return table
function M.capture_window(bufnr, cursor)
  bufnr = resolve(bufnr)
  local analysis = config.get().analysis
  local total = vim.api.nvim_buf_line_count(bufnr)

  local first = math.max(1, cursor.line - analysis.window_before)
  local last = math.min(total, cursor.line + analysis.window_after)

  -- Prefer the enclosing function when Treesitter can find one and it fits.
  local ts = M.get_treesitter_info(bufnr, cursor)
  if ts and ts.enclosing then
    local span = ts.enclosing.end_lnum - ts.enclosing.start_lnum
    if span <= (analysis.window_before + analysis.window_after) then
      first = math.min(first, ts.enclosing.start_lnum)
      last = math.max(last, math.min(total, ts.enclosing.end_lnum))
    end
  end

  return {
    start_lnum = first,
    end_lnum = last,
    cursor_lnum = cursor.line,
    cursor_col = cursor.col,
    lines = vim.api.nvim_buf_get_lines(bufnr, first - 1, last, false),
    enclosing = ts and ts.enclosing or nil,
  }
end

---Capture the context for `bufnr` at the configured depth.
---@param bufnr integer|nil defaults to the current buffer
---@return table context
function M.capture(bufnr)
  bufnr = resolve(bufnr)

  local depth = config.get().analysis.depth
  local cursor = M.get_cursor(bufnr)

  local context = {
    bufnr = bufnr,
    depth = depth,
    buffer = M.capture_buffer(bufnr),
    window = M.capture_window(bufnr, cursor),
    metadata = {
      timestamp = os.time(),
      language = M.detect_language(bufnr),
      mode = vim.fn.mode(),
      treesitter = M.get_treesitter_info(bufnr, cursor),
    },
  }

  if depth == "file" or depth == "project" then
    context.file = M.capture_file(bufnr)
  end

  if depth == "project" then
    context.project = M.capture_project(bufnr)
  end

  return context
end

return M
