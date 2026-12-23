-- ISS-039: adjust the panel without restarting.
local t = require("tests.harness")
local describe, it, expect = t.describe, t.it, t.expect

local config = require("pair.config")
local ui = require("pair.ui.rendering_engine")

local function completion(lnum)
  return {
    rule = "LLM",
    provider = "local_llm",
    category = "completion",
    title = "Complete: x = 1",
    severity = "hint",
    confidence = 0.6,
    lnum = lnum or 1,
    fix = {
      kind = "insert",
      start_lnum = lnum or 1,
      start_col = 0,
      end_lnum = lnum or 1,
      end_col = 0,
      replacement = { "x = 1" },
    },
  }
end

local function finding(lnum)
  return {
    rule = "R013",
    provider = "rules",
    category = "performance",
    title = "Nested loop",
    severity = "warning",
    confidence = 0.6,
    lnum = lnum or 1,
  }
end

local function with_panel(fn, opts)
  config.setup(vim.tbl_deep_extend("force", {
    filetypes = { "lua" },
    auto_trigger = false,
    ui = { layout = "split", auto_open = false },
  }, opts or {}))
  local bufnr = t.make_buffer({ "local a = 1" }, "lua")
  vim.api.nvim_set_current_buf(bufnr)
  ui.state.suggestions = {}
  ui.state.quality_suggestions = {}
  ui.show_recommendations({ completion(1), finding(1) }, bufnr)
  ui.open()

  local ok, err = pcall(fn, bufnr)

  ui.close()
  vim.api.nvim_buf_delete(bufnr, { force = true })
  config.reset()
  if not ok then
    error(err)
  end
end

describe("resizing at runtime", function()
  it("changes the suggestion pane and redraws it", function()
    with_panel(function()
      local before = vim.api.nvim_win_get_config(ui.state.win).height
      expect.truthy(ui.resize("suggestions", before + 2))
      expect.equal(vim.api.nvim_win_get_config(ui.state.win).height, before + 2, "applied without a restart")
    end)
  end)

  it("steps with +n and -n", function()
    with_panel(function()
      local start = config.get().ui.suggestion_height
      ui.resize("suggestions", "+2")
      expect.equal(config.get().ui.suggestion_height, start + 2)
      ui.resize("suggestions", "-2")
      expect.equal(config.get().ui.suggestion_height, start)
    end)
  end)

  it("keeps the two panes from overlapping however far it is pushed", function()
    with_panel(function()
      ui.resize("suggestions", 9999)
      local top = vim.api.nvim_win_get_config(ui.state.win)
      local bottom = vim.api.nvim_win_get_config(ui.state.quality_win)
      expect.truthy(bottom.row >= top.row + top.height, "no overlap")
      expect.truthy(bottom.row + bottom.height <= vim.o.lines, "still on screen")
    end)
  end)

  it("treats width under 1 as a fraction and above as columns", function()
    with_panel(function()
      ui.resize("width", 0.5)
      expect.equal(config.get().ui.width, 0.5)
      ui.resize("width", 60)
      expect.equal(config.get().ui.width, 60, "60 columns, not 60 screens")
    end)
  end)

  it("refuses a value that is not a number", function()
    with_panel(function()
      local before = config.get().ui.suggestion_height
      expect.falsy(ui.resize("suggestions", "bigger"))
      expect.equal(config.get().ui.suggestion_height, before, "unchanged")
    end)
  end)

  it("refuses an unknown target", function()
    with_panel(function()
      expect.falsy(ui.resize("depth", 4))
    end)
  end)

  it("steps the quality pane from what is on screen when it was never set", function()
    with_panel(function()
      expect.falsy(config.get().ui.quality_height, "starts unset - it fills the rest")
      local shown = vim.api.nvim_win_get_config(ui.state.quality_win).height
      ui.resize("quality", "-2")
      expect.equal(config.get().ui.quality_height, shown - 2, "stepped from what was visible, not from nothing")
    end)
  end)

  it("reports the current geometry as a pasteable snippet", function()
    with_panel(function()
      ui.resize("suggestions", 11)
      local report = table.concat(ui.geometry_report(), "\n")
      expect.matches(report, "suggestion_height = 11", "the number you arrived at, ready to keep")
      expect.matches(report, "ui = {")
    end)
  end)

  it("does not write to the user's config file", function()
    -- Session-only by design: a tool that edits your config behind your back
    -- is one you stop trusting.
    with_panel(function()
      local spec = vim.fn.stdpath("config") .. "/lua/plugins/pair.lua"
      local before = vim.fn.filereadable(spec) == 1 and vim.fn.getftime(spec) or -1
      ui.resize("suggestions", 13)
      local after = vim.fn.filereadable(spec) == 1 and vim.fn.getftime(spec) or -1
      expect.equal(after, before, "the spec on disk is untouched")
    end)
  end)
end)
