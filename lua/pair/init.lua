-- Neovim-Pair-Agent
-- Public entry point.
--
-- The previous version required `pair.core`, `pair.integrations`, `pair.ui`
-- and `pair.config` before any of those modules had an `init.lua`, so
-- `require("pair")` always errored. Submodules are now lazy-required so that
-- loading this file is cheap and cannot fail.

-- 0.10 is the floor because vim.system(), vim.fs.joinpath() and
-- vim.list_slice() are load-bearing for the async provider design. CI verified
-- that 0.9.5 could not run the suite; claiming 0.9 support was false.
local MIN_NVIM = { 0, 10, 0 }

local M = {}

M._setup_done = false

---@return boolean ok
---@return string|nil err
local function check_version()
  if vim.fn.has(string.format("nvim-%d.%d", MIN_NVIM[1], MIN_NVIM[2])) == 1 then
    return true, nil
  end
  return false, string.format("pair.nvim requires Neovim >= %d.%d.%d", MIN_NVIM[1], MIN_NVIM[2], MIN_NVIM[3])
end

-- Lazily exposed submodules: `pair.core`, `pair.ui`, ... resolve on first use.
local LAZY = {
  config = "pair.config",
  core = "pair.core",
  agent = "pair.core.agent",
  ui = "pair.ui",
  integrations = "pair.integrations",
  skills = "pair.skills",
  providers = "pair.providers",
  chat = "pair.chat",
  state = "pair.core.state_manager",
}

---Configure and start the agent. Idempotent: calling twice re-applies options
---without duplicating autocmds, keymaps or windows.
---@param opts table|nil
---@return table self
function M.setup(opts)
  local ok, err = check_version()
  if not ok then
    vim.notify(err, vim.log.levels.ERROR)
    return M
  end

  local config = require("pair.config")
  local _, warnings = config.setup(opts)
  for _, warning in ipairs(warnings) do
    vim.notify("pair.nvim: " .. warning, vim.log.levels.WARN)
  end

  local agent = require("pair.core.agent")

  -- Re-running setup must not leave the old augroup/panel behind.
  if M._setup_done then
    agent.stop()
  end

  if not config.get().enabled then
    M._setup_done = true
    return M
  end

  require("pair.core").initialize()
  require("pair.skills").initialize()
  agent.start()
  require("pair.integrations").setup()

  -- Cold model load is ~16s; warm is ~190ms. Pre-warm so the first suggestion
  -- is not a stall. No-op unless the provider is enabled.
  require("pair.providers.local_llm").prewarm()

  if config.get().ranker.enabled then
    require("pair.core.ranker").load()
  end

  M._setup_done = true
  return M
end

---Attach the agent to a buffer (used by LSP `on_attach`).
---@param bufnr integer|nil
---@return boolean attached
function M.attach(bufnr)
  return require("pair.core.agent").attach(bufnr or vim.api.nvim_get_current_buf())
end

---@param bufnr integer|nil
function M.detach(bufnr)
  require("pair.core.agent").detach(bufnr or vim.api.nvim_get_current_buf())
end

---`on_attach` helper for lspconfig: `on_attach = require("pair").on_attach`
---@param client table
---@param bufnr integer
function M.on_attach(client, bufnr)
  require("pair.integrations.lsp").on_attach(client, bufnr)
end

---Analyse a buffer immediately, bypassing the debounce window.
---@param bufnr integer|nil
---@return table[] suggestions
function M.analyze(bufnr)
  return require("pair.core.agent").analyze(bufnr)
end

function M.toggle()
  require("pair.ui.rendering_engine").toggle()
end

function M.stop()
  require("pair.core.agent").stop()
  require("pair.integrations").teardown()
  M._setup_done = false
end

function M.resume()
  require("pair.core.state_manager").resume()
  M.analyze()
end

---Snapshot used by `:PairDebug` and the health check.
---@return table
function M.debug_info()
  local config = require("pair.config")
  local agent = require("pair.core.agent")
  local bufnr = vim.api.nvim_get_current_buf()

  return {
    version = M.version,
    nvim = tostring(vim.version()),
    setup_done = M._setup_done,
    running = agent.is_running(),
    enabled = config.get().enabled,
    buffer = {
      bufnr = bufnr,
      filetype = vim.api.nvim_get_option_value("filetype", { buf = bufnr }),
      supported = agent.is_supported_filetype(bufnr),
      attached = agent.is_attached(bufnr),
      suggestions = #require("pair.core.state_manager").get_suggestions(bufnr),
    },
    graph = (function()
      local ok, g = pcall(require("pair.core.graph").build, bufnr)
      if not ok then
        return { error = tostring(g) }
      end
      return { backend = g.source, accurate = g.accurate, functions = #g.functions }
    end)(),
    -- "Why is the panel not showing?" is the most common question this
    -- command gets asked, and it could not answer it.
    ui = (function()
      local ui = require("pair.ui.rendering_engine")
      local cfg = config.get().ui
      return {
        layout = cfg.layout,
        auto_open = cfg.auto_open,
        width = cfg.width,
        suggestions_window_open = ui.is_open(),
        quality_window_open = ui.quality_is_open(),
        suggestions_listed = #(ui.state.suggestions or {}),
        findings_listed = #(ui.state.quality_suggestions or {}),
        ghost_enabled = require("pair.ui.ghost").enabled(),
        ghost_visible = require("pair.ui.ghost").visible(),
      }
    end)(),
    statistics = require("pair.core.state_manager").get_statistics(),
    integrations = require("pair.integrations").available(),
    skills = require("pair.skills").list(),
  }
end

-- 0.x deliberately: the plugin works and is CI-verified, but the eval corpus
-- is small, there is no completion benchmark yet, and the interactive UI has
-- only been exercised briefly. 1.0 should mean "the interfaces are stable and
-- measured", which is not yet true.
M.version = "0.4.0"

return setmetatable(M, {
  __index = function(_, key)
    local module = LAZY[key]
    if module then
      local value = require(module)
      rawset(M, key, value)
      return value
    end
    return nil
  end,
})
