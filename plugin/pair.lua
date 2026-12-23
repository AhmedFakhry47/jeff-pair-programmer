-- User commands. Loaded automatically by any plugin manager / runtimepath.
-- Guarded so sourcing twice is harmless, and intentionally free of any
-- `require("pair")` at load time (commands stay lazy).

if vim.g.loaded_pair_agent then
  return
end
vim.g.loaded_pair_agent = true

local function command(name, fn, opts)
  vim.api.nvim_create_user_command(name, fn, opts or {})
end

command("PairAnalyze", function()
  local suggestions = require("pair").analyze()
  vim.notify(string.format("pair.nvim: %d suggestion(s)", #suggestions), vim.log.levels.INFO)
end, { desc = "Analyse the current buffer now" })

command("PairResize", function(opts)
  local ui = require("pair.ui.rendering_engine")
  local args = vim.split(vim.trim(opts.args), "%s+")

  if args[1] == "" or args[1] == "show" then
    vim.notify(table.concat(ui.geometry_report(), "\n"), vim.log.levels.INFO)
    return
  end
  if args[1] == "reset" then
    require("pair.config").setup({})
    if ui.is_open() then
      ui.open()
      ui.render()
    end
    vim.notify("pair.nvim: geometry reset to defaults", vim.log.levels.INFO)
    return
  end
  ui.resize(args[1], args[2])
end, {
  desc = "Resize the panel: :PairResize suggestions 12 | width 0.5 | quality +4 | show | reset",
  nargs = "*",
  complete = function(_, line)
    if #vim.split(vim.trim(line), "%s+") > 2 then
      return {}
    end
    return { "width", "suggestions", "quality", "height", "show", "reset" }
  end,
})

command("PairFocus", function(opts)
  -- :PairFocus quality goes straight to the code-quality pane.
  local pane = (opts.args ~= "" and opts.args) or nil
  require("pair.ui.rendering_engine").focus(pane)
end, {
  desc = "Move the cursor into a panel (suggestions | quality)",
  nargs = "?",
  complete = function()
    return { "suggestions", "quality" }
  end,
})

command("PairApplyAll", function()
  local applied, skipped = require("pair.core.agent").apply_all()
  vim.notify(
    string.format("pair.nvim: applied %d fix(es)%s", applied, skipped > 0 and (", skipped " .. skipped) or ""),
    vim.log.levels.INFO
  )
end, { desc = "Apply every applyable fix in this buffer, as one undo step" })

command("PairApplyLine", function()
  -- One line of the suggestion under the cursor. The buffer-range operation
  -- is :PairApplyRange - sharing one name for "a line of the suggestion" and
  -- "a range of buffer lines" was genuinely confusing.
  require("pair.core.agent").apply_current()
end, { desc = "Apply one line of the suggestion on the cursor line" })

command("PairApplyRange", function(opts)
  local agent = require("pair.core.agent")
  local line1 = opts.range > 0 and opts.line1 or 1
  local line2 = opts.range > 0 and opts.line2 or vim.api.nvim_buf_line_count(0)
  local applied, skipped = agent.apply_range(nil, line1, line2)
  vim.notify(
    string.format(
      "pair.nvim: applied %d fix(es) in lines %d-%d%s",
      applied,
      line1,
      line2,
      skipped > 0 and (", skipped " .. skipped) or ""
    ),
    vim.log.levels.INFO
  )
end, { desc = "Apply every rule fix starting in the given line range", range = true })

command("PairToggle", function()
  require("pair").toggle()
end, { desc = "Toggle the suggestion panel" })

command("PairPause", function()
  require("pair.core.agent").ignore_all()
end, { desc = "Pause suggestions for this session" })

command("PairResume", function()
  require("pair").resume()
end, { desc = "Resume suggestions" })

command("PairExplain", function()
  require("pair.core.agent").explain()
end, { desc = "Explain the selected suggestion" })

command("PairStop", function()
  require("pair").stop()
  vim.notify("pair.nvim: stopped", vim.log.levels.INFO)
end, { desc = "Stop the agent and remove all hooks" })

command("PairChat", function(opts)
  local chat = require("pair.chat")
  chat.state.source_bufnr = vim.api.nvim_get_current_buf()
  chat.open()
  if opts.args and opts.args ~= "" then
    chat.send(opts.args, vim.api.nvim_get_current_buf())
  end
end, { nargs = "*", desc = "Open the pair chat buffer, optionally with a question" })

command("PairAsk", function(opts)
  local chat = require("pair.chat")
  local source = vim.api.nvim_get_current_buf()
  local lines = vim.api.nvim_buf_get_lines(source, opts.line1 - 1, opts.line2, false)
  chat.state.source_bufnr = source
  chat.open()
  chat.send(
    string.format("About this selection:\n```\n%s\n```\n%s", table.concat(lines, "\n"), opts.args or ""),
    source
  )
end, { range = true, nargs = "*", desc = "Ask about the selected lines" })

command("PairFeedback", function()
  local feedback = require("pair.core.feedback")
  local enabled = require("pair.config").get().feedback.enabled
  vim.notify(
    string.format(
      "pair.nvim feedback\n  enabled: %s\n  path: %s\n  records: %d",
      tostring(enabled),
      feedback.path(),
      feedback.count()
    ),
    vim.log.levels.INFO
  )
end, { desc = "Show the feedback log location and size" })

command("PairFeedbackClear", function()
  require("pair.core.feedback").clear()
  vim.notify("pair.nvim: feedback log deleted", vim.log.levels.INFO)
end, { desc = "Delete the feedback log" })

command("PairDebug", function()
  local info = require("pair").debug_info()
  vim.notify(vim.inspect(info), vim.log.levels.INFO)
end, { desc = "Print pair.nvim diagnostics" })

command("PairSkill", function(opts)
  local name = opts.fargs[1]
  if not name then
    vim.notify("usage: :PairSkill {" .. table.concat(require("pair.skills").list(), "|") .. "}", vim.log.levels.WARN)
    return
  end
  local result = require("pair.skills").execute(name, { bufnr = vim.api.nvim_get_current_buf() })
  vim.notify(vim.inspect(result), result.ok and vim.log.levels.INFO or vim.log.levels.ERROR)
end, {
  nargs = "*",
  desc = "Run a pair skill",
  complete = function()
    return require("pair.skills").list()
  end,
})
