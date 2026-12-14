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
---
---Only dependencies the plugin actually *uses* are probed. Telescope was
---listed here for a while despite nothing ever calling it - reporting a
---dependency you do not use is a false claim of integration.
---@return table<string, boolean>
function M.available()
  local function has(module)
    return (pcall(require, module))
  end

  return {
    treesitter = has("nvim-treesitter") or vim.treesitter ~= nil,
    lspconfig = has("lspconfig"),
  }
end

return M
