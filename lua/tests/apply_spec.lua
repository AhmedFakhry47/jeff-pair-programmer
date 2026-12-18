-- ISS-028: apply the fix on this line, or every fix in the buffer.
local t = require("tests.harness")
local describe, it, expect = t.describe, t.it, t.expect

local config = require("pair.config")
local agent = require("pair.core.agent")
local state = require("pair.core.state_manager")
local ui = require("pair.ui.rendering_engine")

---Build a buffer with suggestions already registered, bypassing the model.
---@param lines string[]
---@param make fun(bufnr: integer): table[]
local function with_suggestions(lines, make, fn)
  config.setup({ filetypes = { "javascript" }, auto_trigger = false })
  local bufnr = t.make_buffer(lines, "javascript")
  vim.api.nvim_set_current_buf(bufnr)
  state.register_buffer(bufnr, "javascript")

  local suggestions = make(bufnr)
  state.set_suggestions(bufnr, suggestions)
  ui.state.suggestions = {}
  ui.show_recommendations(suggestions, bufnr)

  local ok, err = pcall(fn, bufnr, suggestions)

  ui.close()
  if vim.api.nvim_buf_is_valid(bufnr) then
    vim.api.nvim_buf_delete(bufnr, { force = true })
  end
  config.reset()
  if not ok then
    error(err)
  end
end

---A replace-range fix, as the `==` -> `===` rule produces.
local function eq_fix(bufnr, lnum, col)
  return {
    rule = "R004",
    title = "Loose equality comparison",
    severity = "info",
    confidence = 0.75,
    lnum = lnum,
    changedtick = vim.api.nvim_buf_get_changedtick(bufnr),
    fix = {
      kind = "replace",
      start_lnum = lnum,
      start_col = col,
      end_lnum = lnum,
      end_col = col + 2,
      replacement = { "===" },
    },
  }
end

describe("apply_current", function()
  it("applies ONE line of a multi-line suggestion, keeping the rest", function()
    -- <leader>al takes a line; <leader>aa takes the whole thing. They used to
    -- do the same thing, which made the pair pointless.
    with_suggestions({ "def totals(rows):", "    " }, function(bufnr)
      return {
        {
          rule = "LLM",
          provider = "local_llm",
          category = "completion",
          title = "Complete 3 lines",
          severity = "hint",
          confidence = 0.6,
          lnum = 2,
          changedtick = vim.api.nvim_buf_get_changedtick(bufnr),
          fix = {
            kind = "insert_lines",
            start_lnum = 2,
            start_col = 4,
            end_lnum = 2,
            end_col = 4,
            replacement = { "total = 0", "    for row in rows:", "        total += row" },
          },
        },
      }
    end, function(bufnr)
      vim.api.nvim_win_set_cursor(0, { 2, 4 })
      expect.truthy(agent.apply_current(bufnr))

      local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
      expect.equal(lines[2], "    total = 0", "one line landed")
      expect.equal(#lines, 2, "and only one")

      local left = state.get_suggestions(bufnr)[1]
      expect.equal(#left.fix.replacement, 3, "a leading break plus the two remaining lines")
      expect.matches(left.title, "2 more line")
      expect.equal(
        left.changedtick,
        vim.api.nvim_buf_get_changedtick(bufnr),
        "re-anchored to the buffer as it is now, or the next accept is refused as stale"
      )

      -- And the whole-block key finishes the job.
      ui.state.cursor = 1
      agent.accept()
      expect.same(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false), {
        "def totals(rows):",
        "    total = 0",
        "    for row in rows:",
        "        total += row",
      }, "al then aa gives the same result as aa alone")
    end)
  end)

  it("applies a single-line fix outright", function()
    with_suggestions({
      "if (a == 1) {",
      "  const b = 2;",
      "}",
      "if (c == 3) {}",
    }, function(bufnr)
      return { eq_fix(bufnr, 1, 6), eq_fix(bufnr, 4, 6) }
    end, function(bufnr)
      vim.api.nvim_win_set_cursor(0, { 4, 0 })
      local applied = agent.apply_current(bufnr)

      expect.truthy(applied)
      local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
      expect.equal(lines[4], "if (c === 3) {}", "a one-line fix has no partial form")
      expect.equal(lines[1], "if (a == 1) {", "the other line is untouched")
    end)
  end)

  it("acts on the cursor line, not on the panel selection", function()
    -- These coincide whenever the selection has defaulted to the fix you are
    -- sitting on, which is the common case - so the two keys look identical
    -- until they are deliberately pulled apart.
    with_suggestions({
      "if (a == 1) {",
      "  const b = 2;",
      "}",
      "if (c == 3) {}",
    }, function(bufnr)
      return { eq_fix(bufnr, 1, 6), eq_fix(bufnr, 4, 6) }
    end, function(bufnr)
      -- Panel is on the FIRST entry; cursor is on the line of the second.
      ui.state.cursor = 1
      vim.api.nvim_win_set_cursor(0, { 4, 0 })

      agent.apply_current(bufnr)

      local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
      expect.equal(lines[4], "if (c === 3) {}", "the cursor line was fixed")
      expect.equal(lines[1], "if (a == 1) {", "the selected entry was NOT applied")
    end)
  end)

  it("reports and changes nothing when the cursor line has no fix", function()
    with_suggestions({ "if (a == 1) {", "  const b = 2;", "}" }, function(bufnr)
      return { eq_fix(bufnr, 1, 6) }
    end, function(bufnr)
      vim.api.nvim_win_set_cursor(0, { 2, 0 })
      local before = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)

      local applied = agent.apply_current(bufnr)

      expect.falsy(applied, "nothing on this line")
      expect.same(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false), before, "buffer untouched")
    end)
  end)

  it("picks the most confident when a line carries several fixes", function()
    with_suggestions({ "if (a == 1) {}" }, function(bufnr)
      local low = eq_fix(bufnr, 1, 6)
      low.confidence = 0.2
      low.fix.replacement = { "!==" }
      local high = eq_fix(bufnr, 1, 6)
      high.confidence = 0.9
      return { low, high }
    end, function(bufnr)
      vim.api.nvim_win_set_cursor(0, { 1, 0 })
      agent.apply_current(bufnr)
      expect.equal(vim.api.nvim_buf_get_lines(bufnr, 0, 1, false)[1], "if (a === 1) {}")
    end)
  end)
end)

describe("apply_range", function()
  it("applies only fixes starting inside the range", function()
    with_suggestions({
      "if (a == 1) {",
      "  if (b == 2) {",
      "    return c == 3;",
      "  }",
      "}",
    }, function(bufnr)
      return { eq_fix(bufnr, 1, 6), eq_fix(bufnr, 2, 8), eq_fix(bufnr, 3, 13) }
    end, function(bufnr)
      local applied, skipped = agent.apply_range(bufnr, 2, 3)

      expect.equal(applied, 2, "lines 2 and 3 only")
      expect.equal(skipped, 0)
      expect.same(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false), {
        "if (a == 1) {", -- outside the range, untouched
        "  if (b === 2) {",
        "    return c === 3;",
        "  }",
        "}",
      })
    end)
  end)

  it("treats a single line as a range of one", function()
    with_suggestions({ "if (a == 1) {", "  if (b == 2) {}", "}" }, function(bufnr)
      return { eq_fix(bufnr, 1, 6), eq_fix(bufnr, 2, 8) }
    end, function(bufnr)
      local applied = agent.apply_range(bufnr, 2, 2)
      expect.equal(applied, 1)
      expect.equal(vim.api.nvim_buf_get_lines(bufnr, 0, 1, false)[1], "if (a == 1) {", "line 1 untouched")
      expect.equal(vim.api.nvim_buf_get_lines(bufnr, 1, 2, false)[1], "  if (b === 2) {}")
    end)
  end)

  it("reports when the range holds no fix", function()
    with_suggestions({ "if (a == 1) {", "  const b = 2;", "}" }, function(bufnr)
      return { eq_fix(bufnr, 1, 6) }
    end, function(bufnr)
      local before = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
      local applied, skipped = agent.apply_range(bufnr, 2, 3)
      expect.equal(applied, 0)
      expect.equal(skipped, 0)
      expect.same(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false), before)
    end)
  end)

  it("accepts a reversed range", function()
    with_suggestions({ "if (a == 1) {", "  if (b == 2) {}", "}" }, function(bufnr)
      return { eq_fix(bufnr, 1, 6), eq_fix(bufnr, 2, 8) }
    end, function(bufnr)
      expect.equal(agent.apply_range(bufnr, 2, 1), 2, "line2 < line1 is still a range")
    end)
  end)
end)

describe("apply_all", function()
  it("applies every fix, and matches applying them by hand", function()
    -- Three fixes on separate lines. The bottom-up ordering is the whole point:
    -- applied top-down, each edit shifts the coordinates of the ones below.
    with_suggestions({
      "if (a == 1) {",
      "  if (b == 2) {",
      "    return c == 3;",
      "  }",
      "}",
    }, function(bufnr)
      return { eq_fix(bufnr, 1, 6), eq_fix(bufnr, 2, 8), eq_fix(bufnr, 3, 13) }
    end, function(bufnr)
      local applied, skipped = agent.apply_all(bufnr)

      expect.equal(applied, 3)
      expect.equal(skipped, 0)
      expect.same(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false), {
        "if (a === 1) {",
        "  if (b === 2) {",
        "    return c === 3;",
        "  }",
        "}",
      })
    end)
  end)

  it("is a single undo step", function()
    with_suggestions({ "if (a == 1) {", "  if (b == 2) {}", "}" }, function(bufnr)
      return { eq_fix(bufnr, 1, 6), eq_fix(bufnr, 2, 8) }
    end, function(bufnr)
      local before = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)

      agent.apply_all(bufnr)
      expect.equal(vim.api.nvim_buf_get_lines(bufnr, 0, 1, false)[1], "if (a === 1) {")

      vim.cmd("silent! undo")
      expect.same(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false), before, "one undo restores everything")
    end)
  end)

  it("refuses overlapping fixes instead of corrupting the line", function()
    with_suggestions({ "if (a == 1) {}" }, function(bufnr)
      local first = eq_fix(bufnr, 1, 6)
      first.confidence = 0.9
      local second = eq_fix(bufnr, 1, 7) -- overlaps [6,8) with [7,9)
      second.confidence = 0.4
      return { first, second }
    end, function(bufnr)
      local applied, skipped = agent.apply_all(bufnr)

      expect.equal(applied, 1, "only one of an overlapping pair")
      expect.equal(skipped, 1)
      expect.equal(vim.api.nvim_buf_get_lines(bufnr, 0, 1, false)[1], "if (a === 1) {}", "line is coherent")
    end)
  end)

  it("aborts entirely when the buffer changed since analysis", function()
    with_suggestions({ "if (a == 1) {", "  if (b == 2) {}", "}" }, function(bufnr)
      return { eq_fix(bufnr, 1, 6), eq_fix(bufnr, 2, 8) }
    end, function(bufnr)
      -- The user typed after the suggestions were produced.
      vim.api.nvim_buf_set_lines(bufnr, 3, 3, false, { "// a new line" })
      local before = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)

      local applied, skipped = agent.apply_all(bufnr)

      expect.equal(applied, 0, "nothing applied")
      expect.equal(skipped, 2)
      expect.same(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false), before, "no partial apply")
    end)
  end)

  it("leaves advisory findings alone", function()
    with_suggestions({ "if (a == 1) {}" }, function(bufnr)
      return {
        eq_fix(bufnr, 1, 6),
        -- No fix: R011, R012, R013, R014, R016 are all like this.
        { rule = "R011", title = "6 parameters", severity = "info", confidence = 0.7, lnum = 1 },
      }
    end, function(bufnr)
      local applied, skipped = agent.apply_all(bufnr)

      expect.equal(applied, 1, "only the one with a fix")
      expect.equal(skipped, 0, "an advisory finding is not a skipped fix")

      local remaining = state.get_suggestions(bufnr) or {}
      local kept = false
      for _, s in ipairs(remaining) do
        if s.rule == "R011" then
          kept = true
        end
      end
      expect.truthy(kept, "advisory findings must not be silently dropped")
    end)
  end)

  it("never applies a cursor-anchored completion in bulk", function()
    -- A completion means "write this HERE". Bulk-applying one inserted a
    -- generated function body into the middle of an unrelated function.
    with_suggestions({
      "if (a == 1) {",
      "  const b = 2;",
      "}",
    }, function(bufnr)
      local completion = {
        rule = "LLM",
        provider = "local_llm",
        category = "completion",
        title = "Complete 3 lines: const c = 3;",
        severity = "hint",
        confidence = 0.6,
        lnum = 2,
        changedtick = vim.api.nvim_buf_get_changedtick(bufnr),
        fix = {
          kind = "insert_lines",
          start_lnum = 2,
          start_col = 14,
          end_lnum = 2,
          end_col = 14,
          replacement = { "", "  const c = 3;", "  const d = 4;" },
        },
      }
      return { eq_fix(bufnr, 1, 6), completion }
    end, function(bufnr)
      local applied, skipped = agent.apply_all(bufnr)

      expect.equal(applied, 1, "the rule fix only")
      expect.equal(skipped, 0, "a completion is withheld, not a conflict")
      expect.same(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false), {
        "if (a === 1) {",
        "  const b = 2;",
        "}",
      }, "no generated code inserted")
    end)
  end)

  it("still applies a completion through apply_current", function()
    -- Withheld from bulk, but explicit and cursor-local is exactly when it
    -- should work.
    with_suggestions({ "def f():", "    " }, function(bufnr)
      return {
        {
          rule = "LLM",
          provider = "local_llm",
          category = "completion",
          title = "Complete: return 1",
          severity = "hint",
          confidence = 0.6,
          lnum = 2,
          changedtick = vim.api.nvim_buf_get_changedtick(bufnr),
          fix = {
            kind = "insert",
            start_lnum = 2,
            start_col = 4,
            end_lnum = 2,
            end_col = 4,
            replacement = { "return 1" },
          },
        },
      }
    end, function(bufnr)
      vim.api.nvim_win_set_cursor(0, { 2, 4 })
      expect.truthy(agent.apply_current(bufnr), "explicit apply at the cursor works")
      expect.equal(vim.api.nvim_buf_get_lines(bufnr, 1, 2, false)[1], "    return 1")
    end)
  end)

  it("reports when there is nothing to apply", function()
    with_suggestions({ "const a = 1;" }, function()
      return { { rule = "R011", title = "6 parameters", severity = "info", confidence = 0.7, lnum = 1 } }
    end, function(bufnr)
      local applied, skipped = agent.apply_all(bufnr)
      expect.equal(applied, 0)
      expect.equal(skipped, 0)
    end)
  end)
end)
