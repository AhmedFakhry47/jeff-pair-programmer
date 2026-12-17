-- ISS-033: the panel's own keymaps were unreachable.
local t = require("tests.harness")
local describe, it, expect = t.describe, t.it, t.expect

local config = require("pair.config")
local ui = require("pair.ui.rendering_engine")
local state = require("pair.core.state_manager")

local function fixture(count)
  local suggestions = {}
  for i = 1, count or 2 do
    table.insert(suggestions, {
      rule = "R00" .. i,
      title = "finding " .. i,
      severity = "info",
      confidence = 0.6,
      lnum = i,
    })
  end
  return suggestions
end

local function setup(lines)
  config.setup({ filetypes = { "lua" }, auto_trigger = false, ui = { auto_open = false } })
  local bufnr = t.make_buffer(lines or { "local a = 1", "local b = 2" }, "lua")
  vim.api.nvim_set_current_buf(bufnr)
  state.register_buffer(bufnr, "lua")
  return bufnr
end

local function teardown(bufnr)
  ui.close()
  ui.state.suggestions = {}
  if bufnr and vim.api.nvim_buf_is_valid(bufnr) then
    vim.api.nvim_buf_delete(bufnr, { force = true })
  end
  config.reset()
end

describe("panel focus", function()
  it("moves the cursor into the panel", function()
    local bufnr = setup()
    local source_win = vim.api.nvim_get_current_win()
    ui.state.suggestions = {}
    ui.show_recommendations(fixture(2), bufnr)
    ui.open()
    ui.render()

    expect.equal(vim.api.nvim_get_current_win(), source_win, "opening does not steal focus")

    local focused = ui.focus()

    expect.truthy(focused)
    expect.equal(vim.api.nvim_get_current_win(), ui.state.win, "cursor is now in the panel")

    teardown(bufnr)
  end)

  it("opens the panel first when it is closed", function()
    local bufnr = setup()
    ui.state.suggestions = {}
    ui.show_recommendations(fixture(1), bufnr)
    ui.close()

    expect.falsy(ui.is_open())
    expect.truthy(ui.focus(), "focus opens what it needs")
    expect.truthy(ui.is_open())
    expect.equal(vim.api.nvim_get_current_win(), ui.state.win)

    teardown(bufnr)
  end)

  it("refuses to focus an empty panel", function()
    local bufnr = setup()
    ui.state.suggestions = {}
    ui.show_recommendations({}, bufnr)
    local source_win = vim.api.nvim_get_current_win()

    expect.falsy(ui.focus(), "nothing to review")
    expect.equal(vim.api.nvim_get_current_win(), source_win, "cursor did not move")

    teardown(bufnr)
  end)

  it("hands the cursor back", function()
    local bufnr = setup()
    local source_win = vim.api.nvim_get_current_win()
    ui.state.suggestions = {}
    ui.show_recommendations(fixture(2), bufnr)
    ui.focus()
    expect.equal(vim.api.nvim_get_current_win(), ui.state.win)

    expect.truthy(ui.unfocus())
    expect.equal(vim.api.nvim_get_current_win(), source_win, "back where we started")

    teardown(bufnr)
  end)

  it("falls back to a window showing the source buffer", function()
    -- The window focus came from may be gone by the time the user leaves the
    -- panel; the cursor must not be stranded in a float.
    local bufnr = setup()
    vim.cmd("split")
    local second = vim.api.nvim_get_current_win()
    ui.state.suggestions = {}
    ui.show_recommendations(fixture(1), bufnr)
    ui.focus()

    -- Close the window we came from.
    vim.api.nvim_win_close(second, true)
    ui.state.origin_win = second

    expect.truthy(ui.unfocus(), "found another window with the buffer")
    expect.falsy(vim.api.nvim_get_current_win() == ui.state.win, "not left in the panel")

    teardown(bufnr)
  end)

  it("the panel keymaps exist on its buffer once focused", function()
    local bufnr = setup()
    ui.state.suggestions = {}
    ui.show_recommendations(fixture(2), bufnr)
    ui.focus()

    local maps = {}
    for _, m in ipairs(vim.api.nvim_buf_get_keymap(ui.state.buf, "n")) do
      maps[m.lhs] = true
    end

    expect.truthy(maps["j"], "move down")
    expect.truthy(maps["k"], "move up")
    expect.truthy(maps["q"], "close")
    expect.truthy(maps["<CR>"] or maps["<Cr>"], "accept")

    teardown(bufnr)
  end)
end)
