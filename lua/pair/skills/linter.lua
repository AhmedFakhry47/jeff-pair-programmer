-- linter skill: surface the diagnostics already available for a buffer.
--
-- Deliberately does not shell out: it reports what LSP/other sources have
-- published, which is both fast and dependency-free.

local M = {}

M.name = "linter"
M.description = "Summarise diagnostics for a buffer by severity and source"

local SEVERITY_NAME = {
  [vim.diagnostic.severity.ERROR] = "error",
  [vim.diagnostic.severity.WARN] = "warning",
  [vim.diagnostic.severity.INFO] = "info",
  [vim.diagnostic.severity.HINT] = "hint",
}

---@param args table {bufnr?: integer}
---@return table
function M.execute(args)
  local bufnr = args.bufnr or vim.api.nvim_get_current_buf()
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return { ok = false, error = "invalid buffer: " .. tostring(bufnr) }
  end

  local by_severity, by_source, issues = {}, {}, {}

  for _, diag in ipairs(vim.diagnostic.get(bufnr)) do
    local severity = SEVERITY_NAME[diag.severity] or "info"
    local source = diag.source or "unknown"
    by_severity[severity] = (by_severity[severity] or 0) + 1
    by_source[source] = (by_source[source] or 0) + 1
    table.insert(issues, {
      lnum = diag.lnum + 1,
      severity = severity,
      source = source,
      message = diag.message,
      code = diag.code,
    })
  end

  table.sort(issues, function(a, b)
    return a.lnum < b.lnum
  end)

  return {
    skill = M.name,
    bufnr = bufnr,
    issues = issues,
    summary = {
      total = #issues,
      by_severity = by_severity,
      by_source = by_source,
    },
  }
end

return M
