-- ISS-038: apply mechanical fixes on save.
local t = require("tests.harness")
local describe, it, expect = t.describe, t.it, t.expect

local config = require("pair.config")
local agent = require("pair.core.agent")

local function with_buffer(opts, lines, fn)
  config.setup(vim.tbl_deep_extend("force", {
    filetypes = { "python" },
    auto_trigger = false,
    providers = { "rules" },
    ui = { auto_open = false },
  }, opts))
  local bufnr = t.make_buffer(lines, "python")
  vim.api.nvim_set_current_buf(bufnr)
  agent.attach(bufnr)

  local ok, err = pcall(fn, bufnr)

  agent.detach(bufnr)
  if vim.api.nvim_buf_is_valid(bufnr) then
    vim.api.nvim_buf_delete(bufnr, { force = true })
  end
  config.reset()
  if not ok then
    error(err)
  end
end

describe("auto apply on save", function()
  it("does nothing unless it is turned on", function()
    with_buffer({}, { "def f(rows):", '    print("DEBUG: x")', "    return rows" }, function(bufnr)
      local before = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
      expect.equal(agent.auto_apply(bufnr), 0, "off by default")
      expect.same(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false), before)
    end)
  end)

  it("removes a debug statement when enabled", function()
    with_buffer({ auto_apply = { on_save = true } }, {
      "def f(rows):",
      '    print("DEBUG: x")',
      "    return rows",
    }, function(bufnr)
      expect.equal(agent.auto_apply(bufnr), 1)
      expect.same(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false), {
        "def f(rows):",
        "    return rows",
      })
    end)
  end)

  it("is a single undo step", function()
    with_buffer({ auto_apply = { on_save = true } }, {
      "def f(rows):",
      '    print("DEBUG: a")',
      '    print("DEBUG: b")',
      "    return rows",
    }, function(bufnr)
      local before = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
      expect.equal(agent.auto_apply(bufnr), 2)

      vim.cmd("silent! undo")
      expect.same(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false), before, "one undo restores the file")
    end)
  end)

  it("respects the confidence floor", function()
    -- R001 is 0.9; a floor above it must stop everything.
    with_buffer({ auto_apply = { on_save = true, min_confidence = 0.95 } }, {
      "def f(rows):",
      '    print("DEBUG: x")',
      "    return rows",
    }, function(bufnr)
      expect.equal(agent.auto_apply(bufnr), 0, "nothing clears the bar")
    end)
  end)

  it("respects a rule allowlist", function()
    with_buffer({ auto_apply = { on_save = true, rules = { "R004" } } }, {
      "def f(rows):",
      '    print("DEBUG: x")',
      "    return rows",
    }, function(bufnr)
      expect.equal(agent.auto_apply(bufnr), 0, "R001 is not on the list")
    end)
  end)

  it("never applies a model completion", function()
    -- A completion is anchored to where the cursor was; a file write has no
    -- business inserting one.
    with_buffer({ auto_apply = { on_save = true }, providers = { "rules", "local_llm" } }, {
      "def f(rows):",
      "    return rows",
    }, function(bufnr)
      local llm = require("pair.providers.local_llm")
      llm.request = function(_, _, _, callback)
        callback(nil, { response = "x = 1" })
        return { kill = function() end }
      end

      local before = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
      agent.auto_apply(bufnr)
      expect.same(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false), before, "no generated code inserted")

      llm.request = nil
    end)
  end)

  it("leaves advisory findings alone", function()
    with_buffer({ auto_apply = { on_save = true } }, {
      "def f(rows, a, b, c, d, e):",
      "    for row in rows:",
      "        for key in row:",
      "            pass",
      "    return rows",
    }, function(bufnr)
      local before = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
      expect.equal(agent.auto_apply(bufnr), 0, "too many parameters has no mechanical fix")
      expect.same(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false), before)
    end)
  end)

  it("does nothing for a buffer it is not attached to", function()
    config.setup({ filetypes = { "python" }, auto_trigger = false, auto_apply = { on_save = true } })
    local bufnr = t.make_buffer({ "def f():", '    print("DEBUG")' }, "python")
    -- Deliberately not attached.
    expect.equal(agent.auto_apply(bufnr), 0)
    vim.api.nvim_buf_delete(bufnr, { force = true })
    config.reset()
  end)
end)
