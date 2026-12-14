-- `:checkhealth pair`

local M = {}

local health = vim.health
local ok_fn, warn_fn, error_fn = health.ok, health.warn, health.error
local info_fn, start_fn = health.info, health.start

---`:checkhealth` runs inside its own scratch buffer, so "the current buffer"
---would always be the health report. Resolve the most relevant real file
---buffer instead: current if it is a normal buffer, else the alternate, else
---the first listed one.
---@return integer|nil
local function target_buffer()
  local function is_normal(buf)
    return buf
      and buf > 0
      and vim.api.nvim_buf_is_valid(buf)
      and vim.api.nvim_get_option_value("buftype", { buf = buf }) == ""
  end

  local current = vim.api.nvim_get_current_buf()
  if is_normal(current) then
    return current
  end

  local alternate = vim.fn.bufnr("#")
  if is_normal(alternate) then
    return alternate
  end

  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.fn.buflisted(buf) == 1 and is_normal(buf) then
      return buf
    end
  end

  return nil
end

function M.check()
  start_fn("pair.nvim")

  -- Neovim version -----------------------------------------------------
  if vim.fn.has("nvim-0.10") == 1 then
    ok_fn("Neovim " .. tostring(vim.version()))
  else
    error_fn("Neovim >= 0.10 is required")
    return
  end

  -- Setup state --------------------------------------------------------
  local pair = require("pair")
  if pair._setup_done then
    ok_fn("setup() has run")
  else
    warn_fn('setup() has not run yet - add require("pair").setup({}) to your config')
  end

  local agent = require("pair.core.agent")
  if agent.is_running() then
    ok_fn("agent is running")
  else
    warn_fn("agent is not running (disabled via config, or :PairStop was used)")
  end

  -- Configuration ------------------------------------------------------
  start_fn("configuration")
  local cfg = require("pair.config").get()
  info_fn(string.format("debounce delay: %dms", cfg.delay_ms))
  info_fn(string.format("analysis depth: %s (max %d lines)", cfg.analysis.depth, cfg.analysis.max_lines))
  info_fn(string.format("filetypes: %s", table.concat(cfg.filetypes, ", ")))
  info_fn(
    string.format(
      "min confidence: %.2f, max suggestions: %d",
      cfg.suggestions.minimum_confidence,
      cfg.suggestions.max_count
    )
  )

  -- Current buffer -----------------------------------------------------
  start_fn("current buffer")
  local bufnr = target_buffer()
  if not bufnr then
    info_fn("no file buffer open - open a file to see whether it is supported")
  else
    local name = vim.fn.fnamemodify(vim.api.nvim_buf_get_name(bufnr), ":t")
    local ft = vim.api.nvim_get_option_value("filetype", { buf = bufnr })
    local label = name ~= "" and name or ("buffer " .. bufnr)

    if ft == "" then
      info_fn(string.format("%s has no filetype - the agent stays idle", label))
    elseif agent.is_supported_filetype(bufnr) then
      ok_fn(string.format("%s: filetype '%s' is supported", label, ft))
      if agent.is_attached(bufnr) then
        ok_fn(
          string.format(
            "agent is attached (%d suggestion(s))",
            #require("pair.core.state_manager").get_suggestions(bufnr)
          )
        )
      else
        info_fn("agent is not attached yet - it attaches on BufEnter")
      end
    else
      warn_fn(string.format("%s: filetype '%s' is not in `filetypes` - add it to enable suggestions", label, ft))
    end
  end

  -- Optional dependencies ----------------------------------------------
  start_fn("optional dependencies")
  local available = require("pair.integrations").available()
  for name, present in pairs(available) do
    if present then
      ok_fn(name .. ": found")
    else
      info_fn(name .. ": not found (optional - features degrade gracefully)")
    end
  end

  -- Skills ---------------------------------------------------------------
  start_fn("skills")
  local skills = require("pair.skills").list()
  if #skills == 0 then
    warn_fn("no skills registered (run setup() first)")
  else
    ok_fn("registered: " .. table.concat(skills, ", "))
  end

  -- Function graph ----------------------------------------------------------
  start_fn("function graph")
  if bufnr then
    local ok, g = pcall(require("pair.core.graph").build, bufnr)
    if not ok then
      error_fn("graph construction failed: " .. tostring(g))
    elseif g.source == "treesitter" then
      ok_fn(string.format("treesitter backend, %d function(s) - accurate ranges", #g.functions))
    elseif g.source == "heuristic" then
      warn_fn(string.format("heuristic backend, %d function(s) - no parser for '%s'", #g.functions, g.language))
      info_fn(string.format("for accurate structural rules: :TSInstall %s", g.language))
    else
      info_fn(string.format("no graph for filetype '%s' - structural rules will not fire", g.language))
    end
  else
    info_fn("no file buffer open")
  end

  -- Providers -------------------------------------------------------------
  start_fn("providers")
  for _, name in ipairs(cfg.providers or {}) do
    local provider = require("pair.providers").get(name)
    if provider then
      ok_fn(string.format("%s: registered", name))
    else
      error_fn(string.format("%s: configured but not registered", name))
    end
  end

  -- Ranker ------------------------------------------------------------------
  start_fn("acceptance ranker")
  local ranker = require("pair.core.ranker")
  if not cfg.ranker.enabled then
    info_fn("disabled - using hand-written confidences")
  elseif ranker.is_loaded() then
    local metrics = (ranker.model().metrics or {})
    ok_fn(
      string.format(
        "loaded: %d records, held-out AUC %s vs baseline %s",
        metrics.records or 0,
        tostring(metrics.held_out_auc),
        tostring(metrics.baseline_auc)
      )
    )
  else
    info_fn(string.format("no model at %s - using hand-written confidences", ranker.path()))
    info_fn("train one with: cd tools && uv run pair-ranker train")
  end

  -- Privacy -----------------------------------------------------------------
  -- This section must state exactly what is sent where (ISS-021). The plugin
  -- previously claimed "no network code at all"; that stopped being true when
  -- the local model provider landed.
  start_fn("privacy")
  ok_fn("no telemetry, no analytics, no remote logging")

  local llm = cfg.local_llm
  if not llm.enabled then
    ok_fn("local model provider disabled - no buffer content is sent anywhere")
  else
    local host = llm.endpoint:match("^https?://([^:/]+)") or "?"
    local is_local = host == "localhost" or host == "127.0.0.1" or host == "::1"

    if is_local then
      warn_fn(
        string.format(
          "buffer content around the cursor IS SENT to %s (model %s). It stays on this machine.",
          llm.endpoint,
          llm.model
        )
      )
    else
      error_fn(
        string.format(
          "buffer content is being sent OFF THIS MACHINE to %s (allow_remote=%s)",
          llm.endpoint,
          tostring(llm.allow_remote)
        )
      )
    end

    local reachable, detail = require("pair.providers.local_llm").probe()
    if reachable then
      ok_fn(detail)
    else
      warn_fn(detail .. " - suggestions from the model will be unavailable")
    end
  end
end

return M
