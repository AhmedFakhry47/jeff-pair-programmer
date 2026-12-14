-- code-review skill: run the full rule set over a buffer on demand.

local context_builder = require("pair.core.context_builder")
local generator = require("pair.core.recommendation_generator")

local M = {}

M.name = "code-review"
M.description = "Run the pair rule set over a buffer and summarise findings"

---@param args table {bufnr?: integer}
---@return table
function M.execute(args)
  local bufnr = args.bufnr or vim.api.nvim_get_current_buf()
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return { ok = false, error = "invalid buffer: " .. tostring(bufnr) }
  end

  local context = context_builder.capture(bufnr)
  local suggestions = generator.generate(context)

  local by_category = {}
  for _, s in ipairs(suggestions) do
    by_category[s.category] = (by_category[s.category] or 0) + 1
  end

  return {
    skill = M.name,
    bufnr = bufnr,
    language = context.metadata.language,
    suggestions = suggestions,
    summary = {
      total = #suggestions,
      by_category = by_category,
    },
  }
end

return M
