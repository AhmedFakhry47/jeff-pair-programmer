-- `pair.integrations` aggregator.

local lsp = require("pair.integrations.lsp")

local M = {}

M.lsp = lsp

function M.setup()
  lsp.setup()
  return M
end

function M.teardown()
  lsp.teardown()
end

---Optional dependency probe, surfaced by `:checkhealth pair`.
---@return table<string, boolean>
function M.available()
  local function has(module)
    return (pcall(require, module))
  end

  return {
    treesitter = has("nvim-treesitter") or vim.treesitter ~= nil,
    telescope = has("telescope"),
    lspconfig = has("lspconfig"),
  }
end

return M
