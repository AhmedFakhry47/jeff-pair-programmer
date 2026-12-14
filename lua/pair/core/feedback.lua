-- Feedback log (ISS-017).
--
-- Appends accept/reject/ignore outcomes to a local JSONL file so a ranker can
-- be trained on them (ISS-018).
--
-- PRIVACY IS THE HARD CONSTRAINT HERE: this records *features*, never source
-- text. Line content and file paths are hashed, never stored verbatim. Opt-in,
-- local file only, no transport.

local config = require("pair.config")

local uv = vim.uv or vim.loop

local M = {}

M._pending = {}
M._flushing = false

---@return string
function M.path()
  local cfg = config.get().feedback
  if cfg.path and cfg.path ~= "" then
    return cfg.path
  end
  return vim.fs.joinpath(vim.fn.stdpath("data"), "pair", "feedback.jsonl")
end

---Stable, non-reversible identifier for a string. sha256 when available,
---otherwise a simple rolling hash - either way the original text is not
---recoverable from the log.
---@param text string|nil
---@return string|nil
function M.hash(text)
  if not text or text == "" then
    return nil
  end

  local ok, digest = pcall(vim.fn.sha256, text)
  if ok and digest then
    return "sha256:" .. digest:sub(1, 16)
  end

  local h = 5381
  for i = 1, #text do
    h = (h * 33 + text:byte(i)) % 2 ^ 32
  end
  return "h:" .. string.format("%x", h)
end

---Extract the features a ranker can learn from. Deliberately excludes the text
---itself; `line_hash` exists only to deduplicate, not to reconstruct.
---@param suggestion table
---@param outcome string "accepted" | "rejected" | "ignored"
---@param extra table|nil
---@return table
function M.features(suggestion, outcome, extra)
  extra = extra or {}
  local text = suggestion.text or ""

  local indent = text:match("^(%s*)") or ""
  local record = {
    ts = os.time(),
    outcome = outcome,
    rule = suggestion.rule,
    provider = suggestion.provider,
    model = suggestion.model,
    category = suggestion.category,
    severity = suggestion.severity,
    confidence = suggestion.confidence,
    lang = extra.lang,
    -- Shape features, not content.
    line_len = #text,
    indent = #indent,
    has_fix = suggestion.fix ~= nil,
    lnum_bucket = math.floor((suggestion.lnum or 1) / 50),
    buffer_lines_bucket = extra.buffer_lines and math.floor(extra.buffer_lines / 100) or nil,
    shown_ms = extra.shown_ms,
    position_in_list = suggestion.index,
    -- Hashes: for dedup/analysis only. The source text is NOT stored.
    line_hash = M.hash(text),
    file_hash = M.hash(extra.path),
  }

  return record
end

---Queue a record. Writing is deferred so typing is never blocked.
---@param suggestion table
---@param outcome string
---@param extra table|nil
function M.record(suggestion, outcome, extra)
  if not config.get().feedback.enabled or not suggestion then
    return
  end

  table.insert(M._pending, M.features(suggestion, outcome, extra))

  if not M._flushing then
    M._flushing = true
    vim.schedule(function()
      M.flush()
    end)
  end
end

---Append queued records to disk.
function M.flush()
  M._flushing = false

  if #M._pending == 0 or not config.get().feedback.enabled then
    M._pending = {}
    return
  end

  local path = M.path()
  vim.fn.mkdir(vim.fs.dirname(path), "p")

  M.rotate_if_needed(path)

  local lines = {}
  for _, record in ipairs(M._pending) do
    table.insert(lines, vim.json.encode(record))
  end
  M._pending = {}

  local fd = io.open(path, "a")
  if not fd then
    vim.notify("pair.nvim: could not write feedback log: " .. path, vim.log.levels.WARN)
    return
  end
  fd:write(table.concat(lines, "\n") .. "\n")
  fd:close()
end

---Keep the log bounded; one rotation, no unbounded archive growth.
---@param path string
function M.rotate_if_needed(path)
  local max_bytes = config.get().feedback.max_bytes
  local stat = uv.fs_stat(path)
  if stat and stat.size and stat.size > max_bytes then
    pcall(os.remove, path .. ".old")
    pcall(os.rename, path, path .. ".old")
  end
end

---@return integer count of records on disk
function M.count()
  local fd = io.open(M.path(), "r")
  if not fd then
    return 0
  end
  local n = 0
  for _ in fd:lines() do
    n = n + 1
  end
  fd:close()
  return n
end

function M.clear()
  M._pending = {}
  pcall(os.remove, M.path())
  pcall(os.remove, M.path() .. ".old")
end

return M
