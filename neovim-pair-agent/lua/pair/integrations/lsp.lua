-- LSP Integration.
--
-- Fixes from the previous version:
--   * autocmd event was `LspAttached` (never fires) -> `LspAttach`
--   * `client.diagnostic_set(...)` does not exist -> `vim.diagnostic.set`
--   * `vim.lsp.get_active_clients` deprecated -> `vim.lsp.get_clients`
--   * `vim.lsp.notify` does not exist -> `client:notify` / `client.notify`
--   * required `pair.attach` which was never exported -> now it is

local config = require("pair.config")

local M = {}

M._augroup = nil
M._clients = {}

---Version-safe client lookup.
---@param filter table|nil
---@return table[]
function M.get_clients(filter)
  local getter = vim.lsp.get_clients or vim.lsp.get_active_clients
  local ok, clients = pcall(getter, filter)
  return (ok and clients) or {}
end

function M.setup()
  if not config.get().lsp.enabled then
    return
  end

  M._augroup = vim.api.nvim_create_augroup("pair_lsp", { clear = true })

  vim.api.nvim_create_autocmd("LspAttach", {
    group = M._augroup,
    callback = function(event)
      pcall(M.on_lsp_attach, event)
    end,
  })

  vim.api.nvim_create_autocmd("LspDetach", {
    group = M._augroup,
    callback = function(event)
      pcall(M.on_lsp_detach, event)
    end,
  })
end

---@param event table
function M.on_lsp_attach(event)
  local client_id = event.data and event.data.client_id
  if client_id then
    M._clients[client_id] = vim.lsp.get_client_by_id(client_id)
  end
  require("pair").attach(event.buf)
end

---@param event table
function M.on_lsp_detach(event)
  local client_id = event.data and event.data.client_id
  if client_id then
    M._clients[client_id] = nil
  end
end

---`on_attach` helper for lspconfig users.
---@param _client table
---@param bufnr integer
function M.on_attach(_client, bufnr)
  require("pair").attach(bufnr)
end

---Diagnostics produced by language servers (i.e. everything except ours).
---@param bufnr integer
---@return table[]
function M.get_lsp_diagnostics(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local pair_ns = require("pair.core.agent").diagnostic_namespace

  local out = {}
  for _, diag in ipairs(vim.diagnostic.get(bufnr)) do
    if diag.namespace ~= pair_ns then
      table.insert(out, diag)
    end
  end
  return out
end

---True when two diagnostics refer to the same line.
---@param a table
---@param b table
---@return boolean
function M.diagnostics_overlap(a, b)
  if not a or not b then
    return false
  end
  return a.lnum == b.lnum
end

---Drop pair suggestions that an LSP already reported on the same line,
---so the user does not read the same problem twice.
---@param bufnr integer
---@param suggestions table[]
---@return table[]
function M.suppress_overlapping(bufnr, suggestions)
  if not config.get().lsp.suppress_overlapping then
    return suggestions
  end

  local lsp_lines = {}
  for _, diag in ipairs(M.get_lsp_diagnostics(bufnr)) do
    lsp_lines[diag.lnum] = true
  end

  local out = {}
  for _, s in ipairs(suggestions) do
    if not lsp_lines[(s.lnum or 1) - 1] then
      table.insert(out, s)
    end
  end
  return out
end

---Merged view: LSP diagnostics first, then non-overlapping pair suggestions.
---@param bufnr integer|nil
---@return table[]
function M.merge_diagnostics(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local merged = {}

  for _, diag in ipairs(M.get_lsp_diagnostics(bufnr)) do
    table.insert(merged, diag)
  end

  local pair_ns = require("pair.core.agent").diagnostic_namespace
  for _, diag in ipairs(vim.diagnostic.get(bufnr, { namespace = pair_ns })) do
    local covered = false
    for _, lsp_diag in ipairs(merged) do
      if M.diagnostics_overlap(lsp_diag, diag) then
        covered = true
        break
      end
    end
    if not covered then
      table.insert(merged, diag)
    end
  end

  return merged
end

---@param client table|nil
---@param capability string
---@return boolean
function M.has_capability(client, capability)
  if not client or not client.server_capabilities then
    return false
  end
  return client.server_capabilities[capability] ~= nil
end

---Notify every attached server. `vim.lsp.notify` never existed.
---@param method string
---@param params table|nil
function M.send_notification(method, params)
  for _, client in ipairs(M.get_clients()) do
    if type(client.notify) == "function" then
      -- 0.11+ uses `client:notify(method, params)`; older versions used the
      -- plain-function form `client.notify(method, params)`. Try both.
      local ok = pcall(client.notify, client, method, params)
      if not ok then
        pcall(client.notify, method, params)
      end
    end
  end
end

function M.teardown()
  if M._augroup then
    pcall(vim.api.nvim_del_augroup_by_id, M._augroup)
    M._augroup = nil
  end
  M._clients = {}
end

return M
