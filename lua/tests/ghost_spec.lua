-- ISS-032: the completion must be visible where the cursor is.
local t = require("tests.harness")
local describe, it, expect = t.describe, t.it, t.expect

local config = require("pair.config")
local ghost = require("pair.ui.ghost")
local agent = require("pair.core.agent")

local function completion(lines, lnum, col)
  return {
    rule = "LLM",
    provider = "local_llm",
    category = "completion",
    title = "Complete: " .. (lines[1] or ""),
    severity = "hint",
    confidence = 0.6,
    lnum = lnum,
    text = lines[1],
    fix = {
      kind = #lines > 1 and "insert_lines" or "insert",
      start_lnum = lnum,
      start_col = col,
      end_lnum = lnum,
      end_col = col,
      replacement = lines,
    },
  }
end

local function with_buffer(lines, fn)
  config.setup({
    filetypes = { "python" },
    auto_trigger = false,
    local_llm = { enabled = true },
    ui = { auto_open = false },
  })
  local bufnr = t.make_buffer(lines, "python")
  vim.api.nvim_set_current_buf(bufnr)
  local ok, err = pcall(fn, bufnr)
  ghost.clear()
  if vim.api.nvim_buf_is_valid(bufnr) then
    vim.api.nvim_buf_delete(bufnr, { force = true })
  end
  config.reset()
  if not ok then
    error(err)
  end
end

local function marks(bufnr)
  return vim.api.nvim_buf_get_extmarks(bufnr, ghost._ns, 0, -1, { details = true })
end

describe("inline ghost text", function()
  it("renders a single-line completion at the cursor", function()
    with_buffer({ "def totals(rows):", "    " }, function(bufnr)
      vim.api.nvim_win_set_cursor(0, { 2, 4 })
      expect.truthy(ghost.show(bufnr, completion({ "return sum(rows)" }, 2, 4)))

      local placed = marks(bufnr)
      expect.equal(#placed, 1, "one extmark")
      expect.equal(placed[1][2], 1, "on the cursor line, zero-indexed")
      expect.equal(placed[1][4].virt_text[1][1], "return sum(rows)", "the proposal is what is drawn")
      expect.truthy(ghost.visible())
    end)
  end)

  it("renders the remaining lines of a block below", function()
    with_buffer({ "def totals(rows):", "    " }, function(bufnr)
      vim.api.nvim_win_set_cursor(0, { 2, 4 })
      ghost.show(bufnr, completion({ "total = 0", "    for row in rows:", "        total += row" }, 2, 4))

      local details = marks(bufnr)[1][4]
      expect.equal(details.virt_text[1][1], "total = 0", "first line inline")
      expect.equal(#details.virt_lines, 2, "the rest as virtual lines")
      expect.equal(details.virt_lines[1][1][1], "    for row in rows:")
    end)
  end)

  it("draws everything below when the completion starts on a new line", function()
    with_buffer({ "def totals(rows):", "    rows = load(path)" }, function(bufnr)
      vim.api.nvim_win_set_cursor(0, { 2, 21 })
      ghost.show(bufnr, completion({ "", "    return rows" }, 2, 21))

      local details = marks(bufnr)[1][4]
      expect.falsy(details.virt_text, "nothing to draw inline")
      -- The leading blank positions the block; it is not a line to preview.
      expect.equal(#details.virt_lines, 1, "the one line of content goes below")
      expect.equal(details.virt_lines[1][1][1], "    return rows")
    end)
  end)

  it("applies exactly what is displayed", function()
    with_buffer({ "def totals(rows):", "    " }, function(bufnr)
      vim.api.nvim_win_set_cursor(0, { 2, 4 })
      ghost.show(bufnr, completion({ "return sum(rows)" }, 2, 4))

      expect.truthy(ghost.accept())
      expect.equal(vim.api.nvim_buf_get_lines(bufnr, 1, 2, false)[1], "    return sum(rows)")
      expect.falsy(ghost.visible(), "the ghost is gone once it is real")
    end)
  end)

  it("leaves the cursor after the inserted text", function()
    with_buffer({ "def totals(rows):", "    " }, function(bufnr)
      vim.api.nvim_win_set_cursor(0, { 2, 4 })
      ghost.show(bufnr, completion({ "return sum(rows)" }, 2, 4))
      ghost.accept()

      local pos = vim.api.nvim_win_get_cursor(0)
      local line = vim.api.nvim_buf_get_lines(bufnr, 1, 2, false)[1]
      expect.equal(pos[1], 2)
      -- Normal mode clamps the column to the last character; insert mode is
      -- where this actually runs and allows one past it. Assert "at the end"
      -- rather than an exact column, which would encode the mode.
      expect.truthy(pos[2] >= #line - 1, "cursor sits at the end of the inserted text")
    end)
  end)

  it("accepting with nothing shown does nothing", function()
    with_buffer({ "def totals(rows):", "    " }, function(bufnr)
      local before = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
      expect.falsy(ghost.accept())
      expect.same(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false), before)
    end)
  end)

  it("clears on demand", function()
    with_buffer({ "def totals(rows):", "    " }, function(bufnr)
      ghost.show(bufnr, completion({ "x = 1" }, 2, 4))
      expect.truthy(ghost.visible())
      ghost.clear()
      expect.falsy(ghost.visible())
      expect.equal(#marks(bufnr), 0, "no extmark left behind")
    end)
  end)

  it("draws nothing when the model is disabled", function()
    config.setup({ filetypes = { "python" }, local_llm = { enabled = false }, auto_trigger = false })
    local bufnr = t.make_buffer({ "def f():", "    " }, "python")
    vim.api.nvim_set_current_buf(bufnr)

    expect.falsy(ghost.enabled(), "rule findings have no inline text to show")
    expect.falsy(ghost.show(bufnr, completion({ "x = 1" }, 2, 4)))

    vim.api.nvim_buf_delete(bufnr, { force = true })
    config.reset()
  end)

  it("draws nothing when turned off", function()
    config.setup({
      filetypes = { "python" },
      local_llm = { enabled = true },
      ui = { ghost = { enabled = false } },
      auto_trigger = false,
    })
    local bufnr = t.make_buffer({ "def f():", "    " }, "python")
    vim.api.nvim_set_current_buf(bufnr)

    expect.falsy(ghost.show(bufnr, completion({ "x = 1" }, 2, 4)))

    vim.api.nvim_buf_delete(bufnr, { force = true })
    config.reset()
  end)

  it("refuses a suggestion with no fix", function()
    with_buffer({ "def totals(rows):", "    " }, function(bufnr)
      expect.falsy(ghost.show(bufnr, { category = "completion", lnum = 2 }), "nothing to draw")
    end)
  end)

  it("refuses to anchor past the end of the buffer", function()
    with_buffer({ "def totals(rows):", "    " }, function(bufnr)
      expect.falsy(ghost.show(bufnr, completion({ "x = 1" }, 99, 0)), "that line does not exist")
    end)
  end)
end)

describe("accepting one line at a time", function()
  local state = require("pair.core.state_manager")

  it("inserts only the first line and keeps the rest showing", function()
    with_buffer({ "def totals(rows):", "    " }, function(bufnr)
      vim.api.nvim_win_set_cursor(0, { 2, 4 })
      ghost.show(bufnr, completion({ "total = 0", "    for row in rows:", "        total += row" }, 2, 4))

      expect.truthy(ghost.accept_line())

      local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
      expect.equal(lines[2], "    total = 0", "one line landed")
      expect.equal(#lines, 2, "and only one")
      expect.truthy(ghost.visible(), "the remainder is still offered")

      local drawn = marks(bufnr)[1][4]
      expect.equal(#drawn.virt_lines, 2, "two lines left to take")
    end)
  end)

  it("walks the whole block, then clears", function()
    with_buffer({ "def totals(rows):", "    " }, function(bufnr)
      vim.api.nvim_win_set_cursor(0, { 2, 4 })
      ghost.show(bufnr, completion({ "total = 0", "    for row in rows:", "        total += row" }, 2, 4))

      ghost.accept_line()
      ghost.accept_line()
      expect.truthy(ghost.visible(), "one line still to go")
      ghost.accept_line()

      expect.falsy(ghost.visible(), "nothing left to show")
      expect.same(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false), {
        "def totals(rows):",
        "    total = 0",
        "    for row in rows:",
        "        total += row",
      }, "same result as accepting the block in one go")
    end)
  end)

  it("takes the line break and the first line together", function()
    -- A completion that starts on a new line: accepting a bare blank line is
    -- not a unit anyone wants.
    with_buffer({ "def totals(rows):", "    rows = load(path)" }, function(bufnr)
      vim.api.nvim_win_set_cursor(0, { 2, 21 })
      ghost.show(bufnr, completion({ "", "    total = 0", "    return total" }, 2, 21))

      ghost.accept_line()

      local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
      expect.equal(lines[2], "    rows = load(path)", "the anchor line is untouched")
      expect.equal(lines[3], "    total = 0", "content came with the line break")
      expect.truthy(ghost.visible(), "one line remains")
    end)
  end)

  it("behaves like a full accept for a single-line completion", function()
    with_buffer({ "def totals(rows):", "    " }, function(bufnr)
      vim.api.nvim_win_set_cursor(0, { 2, 4 })
      ghost.show(bufnr, completion({ "return sum(rows)" }, 2, 4))

      expect.truthy(ghost.accept_line())
      expect.equal(vim.api.nvim_buf_get_lines(bufnr, 1, 2, false)[1], "    return sum(rows)")
      expect.falsy(ghost.visible())
    end)
  end)

  it("updates the panel entry to the remainder", function()
    with_buffer({ "def totals(rows):", "    " }, function(bufnr)
      local suggestion = completion({ "total = 0", "    return total" }, 2, 4)
      state.set_suggestions(bufnr, { suggestion })
      vim.api.nvim_win_set_cursor(0, { 2, 4 })
      ghost.show(bufnr, suggestion)

      ghost.accept_line()

      local entry = state.get_suggestions(bufnr)[1]
      expect.equal(#entry.fix.replacement, 2, "a leading break plus the one remaining line")
      expect.equal(entry.fix.replacement[2], "    return total", "the line already taken is gone")
      expect.matches(entry.title, "1 more line")
    end)
  end)

  it("records one acceptance for the whole block, not one per line", function()
    with_buffer({ "def totals(rows):", "    " }, function(bufnr)
      local feedback = require("pair.core.feedback")
      local recorded = 0
      local real = feedback.record
      feedback.record = function(...)
        recorded = recorded + 1
        return real(...)
      end

      vim.api.nvim_win_set_cursor(0, { 2, 4 })
      ghost.show(bufnr, completion({ "a = 1", "    b = 2", "    c = 3" }, 2, 4))
      ghost.accept_line()
      ghost.accept_line()

      feedback.record = real
      expect.equal(recorded, 1, "the ranker must not see one suggestion as several")
    end)
  end)

  it("does nothing when there is no ghost", function()
    with_buffer({ "def totals(rows):", "    " }, function(bufnr)
      local before = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
      expect.falsy(ghost.accept_line())
      expect.same(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false), before)
    end)
  end)
end)

describe("walking the proposed block", function()
  local agent_mod = require("pair.core.agent")

  it("starts with the first line highlighted", function()
    with_buffer({ "def totals(rows):", "    " }, function(bufnr)
      vim.api.nvim_win_set_cursor(0, { 2, 4 })
      ghost.show(bufnr, completion({ "a = 1", "    b = 2", "    c = 3" }, 2, 4))
      expect.equal(ghost.selected_count(), 1, "take one line unless told otherwise")
    end)
  end)

  it("moves the highlight down and back up", function()
    with_buffer({ "def totals(rows):", "    " }, function(bufnr)
      vim.api.nvim_win_set_cursor(0, { 2, 4 })
      ghost.show(bufnr, completion({ "a = 1", "    b = 2", "    c = 3" }, 2, 4))

      expect.truthy(ghost.select(1))
      expect.equal(ghost.selected_count(), 2)
      expect.truthy(ghost.select(1))
      expect.equal(ghost.selected_count(), 3)

      expect.truthy(ghost.select(-1))
      expect.equal(ghost.selected_count(), 2)
    end)
  end)

  it("stops at both ends instead of wrapping", function()
    with_buffer({ "def totals(rows):", "    " }, function(bufnr)
      vim.api.nvim_win_set_cursor(0, { 2, 4 })
      ghost.show(bufnr, completion({ "a = 1", "    b = 2" }, 2, 4))

      expect.falsy(ghost.select(-1), "already at the top")
      ghost.select(1)
      expect.falsy(ghost.select(1), "already at the bottom")
      expect.equal(ghost.selected_count(), 2)
    end)
  end)

  it("takes everything down to the highlighted line", function()
    with_buffer({ "def totals(rows):", "    " }, function(bufnr)
      vim.api.nvim_win_set_cursor(0, { 2, 4 })
      ghost.show(bufnr, completion({ "a = 1", "    b = 2", "    c = 3" }, 2, 4))

      ghost.select(1) -- highlight line 2
      expect.truthy(ghost.accept_selected())

      local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
      expect.equal(lines[2], "    a = 1", "line 1 came too - it has to")
      expect.equal(lines[3], "    b = 2", "down to the highlight")
      expect.equal(#lines, 3, "and no further")
      expect.truthy(ghost.visible(), "the third line is still on offer")
    end)
  end)

  it("resets the highlight for the remainder", function()
    with_buffer({ "def totals(rows):", "    " }, function(bufnr)
      vim.api.nvim_win_set_cursor(0, { 2, 4 })
      ghost.show(bufnr, completion({ "a = 1", "    b = 2", "    c = 3" }, 2, 4))
      ghost.select(1)
      ghost.accept_selected()

      expect.equal(ghost.selected_count(), 1, "a fresh block starts at its first line")
    end)
  end)

  it("marks the taken lines with a different highlight", function()
    with_buffer({ "def totals(rows):", "    " }, function(bufnr)
      vim.api.nvim_win_set_cursor(0, { 2, 4 })
      ghost.show(bufnr, completion({ "a = 1", "    b = 2", "    c = 3" }, 2, 4))
      ghost.select(1)

      local details = marks(bufnr)[1][4]
      expect.equal(details.virt_lines[1][1][2], "CursorLine", "second line is within the selection")
      expect.equal(details.virt_lines[2][1][2], "Comment", "third is not")
      -- The text itself must not change: the preview is what gets inserted.
      expect.equal(details.virt_lines[1][1][1], "    b = 2")
    end)
  end)

  it("<leader>al honours the highlight", function()
    with_buffer({ "def totals(rows):", "    " }, function(bufnr)
      local suggestion = completion({ "a = 1", "    b = 2", "    c = 3" }, 2, 4)
      suggestion.changedtick = vim.api.nvim_buf_get_changedtick(bufnr)
      require("pair.core.state_manager").set_suggestions(bufnr, { suggestion })
      vim.api.nvim_win_set_cursor(0, { 2, 4 })
      ghost.show(bufnr, suggestion)
      ghost.select(1)

      agent_mod.apply_current(bufnr)

      local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
      expect.equal(lines[2], "    a = 1")
      expect.equal(lines[3], "    b = 2", "two lines, because two were highlighted")
      expect.equal(#lines, 3)
    end)
  end)
end)

describe("the accept key", function()
  it("treats a built-in mapping as available", function()
    -- Neovim ships an insert-mode <Tab> (snippet jump) with a negative sid.
    -- Treating that as "taken" meant the feature never bound on a clean
    -- install - and the fallthrough re-sends the key, so the default still
    -- runs underneath.
    expect.falsy(agent.key_is_taken({ lhs = "<Tab>", sid = -8, desc = "vim.snippet.jump" }))
    expect.falsy(agent.key_is_taken(nil), "nothing mapped")
    expect.falsy(agent.key_is_taken({}), "no lhs is nothing mapped")
  end)

  it("treats a user or plugin mapping as taken", function()
    expect.truthy(agent.key_is_taken({ lhs = "<Tab>", sid = 12, desc = "cmp" }))
    expect.truthy(agent.key_is_taken({ lhs = "<Tab>", sid = 0 }), "sid 0 is a real script")
  end)

  it("binds our mapping when the key is free", function()
    config.setup({
      filetypes = { "python" },
      local_llm = { enabled = true },
      ui = { ghost = { accept_key = "<C-j>" } },
      auto_trigger = false,
    })
    pcall(vim.keymap.del, "i", "<C-j>")
    agent.setup_keymaps()

    local after = vim.fn.maparg("<C-j>", "i", false, true)
    expect.matches(after.desc or "", "pair", "ours is bound")

    pcall(vim.keymap.del, "i", "<C-j>")
    config.reset()
  end)

  it("leaves another plugin's mapping alone", function()
    vim.keymap.set("i", "<C-q>", function() end, { desc = "someone else" })

    config.setup({
      filetypes = { "python" },
      local_llm = { enabled = true },
      ui = { ghost = { accept_key = "<C-q>" } },
      auto_trigger = false,
    })
    agent._ghost_key_warned = false
    agent.setup_keymaps()

    local after = vim.fn.maparg("<C-q>", "i", false, true)
    expect.equal(after.desc, "someone else", "not stolen")

    vim.keymap.del("i", "<C-q>")
    config.reset()
  end)

  it("binds nothing when the key is false", function()
    config.setup({
      filetypes = { "python" },
      local_llm = { enabled = true },
      ui = { ghost = { accept_key = false } },
      auto_trigger = false,
    })
    agent.setup_keymaps()

    local after = vim.fn.maparg("<Tab>", "i", false, true)
    expect.falsy((after.desc or ""):match("pair"), "opted out")

    config.reset()
  end)
end)

describe("ghost and the panel agree", function()
  it("shows the same text the panel lists", function()
    with_buffer({ "def totals(rows):", "    " }, function(bufnr)
      local suggestion = completion({ "return sum(rows)" }, 2, 4)
      vim.api.nvim_win_set_cursor(0, { 2, 4 })
      ghost.show(bufnr, suggestion)

      local drawn = marks(bufnr)[1][4].virt_text[1][1]
      expect.equal(drawn, suggestion.fix.replacement[1], "one source of truth")

      -- And applying through the agent gives the same result as ghost.accept.
      agent.apply_fix(bufnr, suggestion.fix)
      expect.equal(vim.api.nvim_buf_get_lines(bufnr, 1, 2, false)[1], "    " .. drawn)
    end)
  end)
end)
