-- ISS-036: completions and code-quality findings belong in different panes.
local t = require("tests.harness")
local describe, it, expect = t.describe, t.it, t.expect

local config = require("pair.config")
local ui = require("pair.ui.rendering_engine")

local function completion(lnum)
  return {
    rule = "LLM",
    provider = "local_llm",
    category = "completion",
    title = "Complete 3 lines: total = 0",
    severity = "hint",
    confidence = 0.6,
    lnum = lnum or 2,
    fix = {
      kind = "insert",
      start_lnum = lnum or 2,
      start_col = 0,
      end_lnum = lnum or 2,
      end_col = 0,
      replacement = { "total = 0" },
    },
  }
end

local function finding(rule, lnum, title)
  return {
    rule = rule,
    provider = "rules",
    category = "performance",
    title = title or "Nested loop - quadratic cost",
    severity = "warning",
    confidence = 0.6,
    lnum = lnum,
  }
end

local function with_layout(layout, fn)
  config.setup({ filetypes = { "lua" }, auto_trigger = false, ui = { layout = layout, auto_open = false } })
  local bufnr = t.make_buffer({ "local a = 1", "local b = 2" }, "lua")
  vim.api.nvim_set_current_buf(bufnr)
  ui.state.suggestions = {}
  ui.state.quality_suggestions = {}
  local ok, err = pcall(fn, bufnr)
  ui.close()
  if vim.api.nvim_buf_is_valid(bufnr) then
    vim.api.nvim_buf_delete(bufnr, { force = true })
  end
  config.reset()
  if not ok then
    error(err)
  end
end

local function text(buf)
  return table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
end

describe("split layout", function()
  it("puts completions and findings in different panes", function()
    with_layout("split", function(bufnr)
      ui.show_recommendations({ finding("R013", 5), completion(2), finding("R011", 7, "7 parameters") }, bufnr)
      ui.open()
      ui.render()

      local suggestions = text(ui.state.buf)
      local quality = text(ui.state.quality_buf)

      expect.matches(suggestions, "Complete 3 lines", "the completion is in the top pane")
      expect.falsy(suggestions:match("Nested loop"), "findings are not")

      expect.matches(quality, "Nested loop", "findings are in the quality pane")
      expect.matches(quality, "7 parameters")
      expect.falsy(quality:match("Complete 3 lines"), "the completion is not")
    end)
  end)

  it("opens both panes without overlapping", function()
    with_layout("split", function(bufnr)
      ui.show_recommendations({ completion(2), finding("R013", 5) }, bufnr)
      ui.open()

      expect.truthy(ui.is_open(), "suggestion pane")
      expect.truthy(ui.quality_is_open(), "quality pane")

      local top = vim.api.nvim_win_get_config(ui.state.win)
      local bottom = vim.api.nvim_win_get_config(ui.state.quality_win)

      expect.equal(top.col, bottom.col, "same edge")
      expect.equal(top.width, bottom.width, "same width")
      expect.truthy(bottom.row > top.row + top.height, "the quality pane starts below the suggestion pane")
    end)
  end)

  it("sizes each pane from its own setting", function()
    config.setup({
      filetypes = { "lua" },
      auto_trigger = false,
      ui = { layout = "split", auto_open = false, suggestion_height = 5, quality_height = 7 },
    })
    local bufnr = t.make_buffer({ "local a = 1" }, "lua")
    vim.api.nvim_set_current_buf(bufnr)
    ui.state.suggestions = {}
    ui.show_recommendations({ completion(1), finding("R013", 1) }, bufnr)
    ui.open()

    expect.equal(vim.api.nvim_win_get_config(ui.state.win).height, 5, "suggestion pane")
    expect.equal(vim.api.nvim_win_get_config(ui.state.quality_win).height, 7, "quality pane")

    ui.close()
    vim.api.nvim_buf_delete(bufnr, { force = true })
    config.reset()
  end)

  it("ignores a height that would not fit", function()
    config.setup({
      filetypes = { "lua" },
      auto_trigger = false,
      ui = { layout = "split", auto_open = false, suggestion_height = 5, quality_height = 9999 },
    })
    local bufnr = t.make_buffer({ "local a = 1" }, "lua")
    vim.api.nvim_set_current_buf(bufnr)
    ui.state.suggestions = {}
    ui.show_recommendations({ completion(1), finding("R013", 1) }, bufnr)
    ui.open()

    local bottom = vim.api.nvim_win_get_config(ui.state.quality_win)
    expect.truthy(bottom.row + bottom.height <= vim.o.lines, "clamped to fit rather than pushed off screen")

    ui.close()
    vim.api.nvim_buf_delete(bufnr, { force = true })
    config.reset()
  end)

  it("keeps the panes aligned after a resize", function()
    with_layout("split", function(bufnr)
      ui.show_recommendations({ completion(2), finding("R013", 5) }, bufnr)
      ui.open()

      local columns = vim.o.columns
      vim.o.columns = math.max(80, columns - 20)
      ui.open() -- what VimResized triggers

      local top = vim.api.nvim_win_get_config(ui.state.win)
      local bottom = vim.api.nvim_win_get_config(ui.state.quality_win)
      expect.equal(top.col, bottom.col, "still the same edge")
      expect.equal(top.width, bottom.width, "still the same width")

      vim.o.columns = columns
    end)
  end)

  it("shows the quality pane even with no completion", function()
    with_layout("split", function(bufnr)
      ui.show_recommendations({ finding("R013", 5) }, bufnr)
      ui.open()
      ui.render()

      expect.equal(#ui.state.suggestions, 0, "nothing to insert")
      expect.matches(text(ui.state.quality_buf), "Nested loop", "but plenty to say")
    end)
  end)

  it("auto-opens for findings alone", function()
    -- The panel never appeared on files with findings and no completion:
    -- show_recommendations returned early before reaching auto_open, so
    -- exactly the files with the most to say showed nothing.
    config.setup({
      filetypes = { "lua" },
      auto_trigger = false,
      ui = { layout = "split", auto_open = true },
    })
    local bufnr = t.make_buffer({ "local a = 1" }, "lua")
    vim.api.nvim_set_current_buf(bufnr)
    ui.close()
    ui.state.suggestions = {}
    ui.state.quality_suggestions = {}

    ui.show_recommendations({ finding("R013", 1) }, bufnr)

    expect.truthy(ui.quality_is_open(), "opened without being asked")
    expect.matches(text(ui.state.quality_buf), "Nested loop")

    ui.close()
    vim.api.nvim_buf_delete(bufnr, { force = true })
    config.reset()
  end)

  it("closing takes both panes", function()
    with_layout("split", function(bufnr)
      ui.show_recommendations({ completion(2), finding("R013", 5) }, bufnr)
      ui.open()
      expect.truthy(ui.quality_is_open())

      ui.close()
      expect.falsy(ui.is_open())
      expect.falsy(ui.quality_is_open(), "no orphan float left behind")
    end)
  end)

  it("findings cannot crowd out the completion", function()
    with_layout("split", function(bufnr)
      local many = { completion(2) }
      for i = 1, 20 do
        table.insert(many, finding("R0" .. i, i, "finding " .. i))
      end
      ui.show_recommendations(many, bufnr)
      ui.open()
      ui.render()

      expect.matches(text(ui.state.buf), "Complete 3 lines", "still visible with 20 findings")
    end)
  end)
end)

describe("acting on the quality pane", function()
  local agent = require("pair.core.agent")
  local state = require("pair.core.state_manager")

  it("selects a finding when there is no completion", function()
    -- The split made the quality pane read-only: nothing selected in it, and
    -- <leader>aa had no target on a file with findings and no completion.
    with_layout("split", function(bufnr)
      ui.show_recommendations({ finding("R013", 5), finding("R011", 7, "7 parameters") }, bufnr)
      ui.open()
      ui.render()

      expect.equal(#ui.state.suggestions, 0, "nothing to insert")
      local current = ui.current_suggestion()
      expect.truthy(current, "but something is selected")
      expect.equal(current.rule, "R013")
    end)
  end)

  it("focuses the quality pane when asked", function()
    with_layout("split", function(bufnr)
      ui.show_recommendations({ completion(2), finding("R013", 5) }, bufnr)
      ui.open()

      expect.truthy(ui.focus("quality"))
      expect.equal(vim.api.nvim_get_current_win(), ui.state.quality_win)
      expect.equal(ui.current_suggestion().rule, "R013", "the selection follows the focused pane")

      expect.truthy(ui.focus("suggestions"))
      expect.equal(ui.current_suggestion().category, "completion")
    end)
  end)

  it("focuses the quality pane by default when there is no completion", function()
    with_layout("split", function(bufnr)
      ui.show_recommendations({ finding("R013", 5) }, bufnr)
      ui.open()

      expect.truthy(ui.focus(), "no completion, so the findings are what there is to review")
      expect.equal(vim.api.nvim_get_current_win(), ui.state.quality_win)
    end)
  end)

  it("moves the selection within the focused pane", function()
    with_layout("split", function(bufnr)
      ui.show_recommendations({ finding("R013", 5), finding("R011", 7, "7 parameters") }, bufnr)
      ui.open()
      ui.focus("quality")

      expect.equal(ui.current_suggestion().rule, "R013")
      ui.move(1)
      expect.equal(ui.current_suggestion().rule, "R011", "j moves within the quality list")
    end)
  end)

  it("applies a fix from the quality pane", function()
    config.setup({
      filetypes = { "javascript" },
      auto_trigger = false,
      ui = { layout = "split", auto_open = false },
    })
    local bufnr = t.make_buffer({ "if (a == 1) {", "  return 2;", "}" }, "javascript")
    vim.api.nvim_set_current_buf(bufnr)
    state.register_buffer(bufnr, "javascript")

    local fix = {
      rule = "R004",
      provider = "rules",
      category = "best_practices",
      title = "Loose equality comparison",
      severity = "info",
      confidence = 0.75,
      lnum = 1,
      changedtick = vim.api.nvim_buf_get_changedtick(bufnr),
      fix = {
        kind = "replace",
        start_lnum = 1,
        start_col = 6,
        end_lnum = 1,
        end_col = 8,
        replacement = { "===" },
      },
    }
    state.set_suggestions(bufnr, { fix })
    ui.state.suggestions = {}
    ui.show_recommendations({ fix }, bufnr)
    ui.open()
    ui.focus("quality")

    agent.accept()

    expect.equal(vim.api.nvim_buf_get_lines(bufnr, 0, 1, false)[1], "if (a === 1) {", "applied from the quality pane")

    ui.close()
    vim.api.nvim_buf_delete(bufnr, { force = true })
    config.reset()
  end)
end)

describe("single layout", function()
  it("keeps everything in one pane", function()
    with_layout("single", function(bufnr)
      ui.show_recommendations({ completion(2), finding("R013", 5) }, bufnr)
      ui.open()
      ui.render()

      local shown = text(ui.state.buf)
      expect.matches(shown, "Complete 3 lines")
      expect.matches(shown, "Nested loop", "both in the same list, as before")
      expect.falsy(ui.quality_is_open(), "no second pane")
    end)
  end)

  it("closes the second pane when switching back", function()
    config.setup({ filetypes = { "lua" }, auto_trigger = false, ui = { layout = "split", auto_open = false } })
    local bufnr = t.make_buffer({ "local a = 1" }, "lua")
    vim.api.nvim_set_current_buf(bufnr)
    ui.state.suggestions = {}
    ui.show_recommendations({ completion(1), finding("R013", 1) }, bufnr)
    ui.open()
    expect.truthy(ui.quality_is_open())

    config.setup({ filetypes = { "lua" }, auto_trigger = false, ui = { layout = "single", auto_open = false } })
    ui.open()
    expect.falsy(ui.quality_is_open(), "the pane went away with the layout")

    ui.close()
    vim.api.nvim_buf_delete(bufnr, { force = true })
    config.reset()
  end)
end)
