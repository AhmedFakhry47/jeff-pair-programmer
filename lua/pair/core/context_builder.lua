-- Context Builder.
--
-- Captures the code context the recommendation engine reasons about.
-- Every function is dot-called and references the module table explicitly:
-- the previous version used `self` inside `.`-defined functions, which is nil.

local config = require("pair.config")

-- `vim.uv` is the 0.10+ name for `vim.loop`.
local uv = vim.uv or vim.loop

local M = {}

-- `vim.lsp.get_clients` replaced `get_active_clients` in 0.10.
local function lsp_clients(bufnr)
  local getter = vim.lsp.get_clients or vim.lsp.get_active_clients
  local ok, clients = pcall(getter, { bufnr = bufnr })
  if ok and clients then
    return clients
  end
  return {}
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
  bufnr = bufnr or 0
  local ft = vim.api.nvim_get_option_value("filetype", { buf = bufnr })
  if ft and ft ~= "" then
    return ft
  end

  local name = vim.api.nvim_buf_get_name(bufnr)
  local ext = name:match("%.([%w_]+)$")
  return (ext and EXT_TO_LANG[ext]) or "unknown"
end

---@param bufnr integer
---@return table|nil treesitter info, nil when no parser is available
function M.get_treesitter_info(bufnr)
  bufnr = bufnr or 0
  if not config.get().analysis.enable_treesitter then
    return nil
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

  local root = tree:root()
  return {
    lang = parser:lang(),
    root_type = root:type(),
    node_count = root:child_count(),
  }
end

---Cursor position for the window currently displaying `bufnr` (or 0,0).
---@param bufnr integer
---@return table {line=1-indexed, col=0-indexed}
function M.get_cursor(bufnr)
  bufnr = bufnr or 0
  local win = vim.api.nvim_get_current_win()
  if vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_buf(win) == bufnr then
    local pos = vim.api.nvim_win_get_cursor(win)
    return { line = pos[1], col = pos[2] }
  end
  return { line = 1, col = 0 }
end

---@param bufnr integer
---@return table
function M.capture_buffer(bufnr)
  bufnr = bufnr or 0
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
  bufnr = bufnr or 0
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
  bufnr = bufnr or 0
  local name = vim.api.nvim_buf_get_name(bufnr)
  local start = name ~= "" and vim.fn.fnamemodify(name, ":p:h") or nil
  local root, marker = M.find_project_root(start)

  local clients = lsp_clients(bufnr)
  local servers = {}
  for _, client in ipairs(clients) do
    table.insert(servers, client.name)
  end

  return {
    root = root,
    marker = marker,
    lsp = { count = #clients, servers = servers },
  }
end

---@return table
function M.capture_workspace()
  local open = {}
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(b) then
      local name = vim.api.nvim_buf_get_name(b)
      if name ~= "" then
        table.insert(open, name)
      end
    end
  end

  return {
    buffer_count = #open,
    open_files = open,
  }
end

---Capture the context for `bufnr` at the configured depth.
---@param bufnr integer|nil defaults to the current buffer
---@return table context
function M.capture(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()

  local depth = config.get().analysis.depth
  local context = {
    bufnr = bufnr,
    depth = depth,
    buffer = M.capture_buffer(bufnr),
    metadata = {
      timestamp = os.time(),
      language = M.detect_language(bufnr),
      mode = vim.fn.mode(),
      treesitter = M.get_treesitter_info(bufnr),
    },
  }

  if depth == "file" or depth == "project" then
    context.file = M.capture_file(bufnr)
  end

  if depth == "project" then
    context.project = M.capture_project(bufnr)
    context.workspace = M.capture_workspace()
  end

  return context
end

return M
