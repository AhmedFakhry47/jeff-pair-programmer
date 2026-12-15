-- ISS-025: multi-line completions, and ISS-026's graph summary in the prompt.

local t = require("tests.harness")
local describe, it, expect = t.describe, t.it, t.expect

local config = require("pair.config")
local agent = require("pair.core.agent")
local generator = require("pair.core.recommendation_generator")
local providers = require("pair.providers")
local llm = require("pair.providers.local_llm")
local ui = require("pair.ui.rendering_engine")
local pair = require("pair")
local state = require("pair.core.state_manager")
local indent = require("pair.core.indent")

local function stub(response)
  local record = { bodies = {} }
  llm.request = function(_url, body, _opts, callback)
    table.insert(record.bodies, body)
    callback(nil, { response = response })
    return { kill = function() end }
  end
  return record
end

local function ctx(lines, cursor_lnum, cursor_col, bufnr)
  return {
    bufnr = bufnr,
    window = {
      start_lnum = 1,
      end_lnum = #lines,
      cursor_lnum = cursor_lnum,
      cursor_col = cursor_col or 0,
      lines = lines,
    },
    buffer = { lines = lines, line_count = #lines },
    metadata = { language = "python" },
  }
end

describe("reindent", function()
  local function with_buffer(lines, setup, fn)
    local bufnr = t.make_buffer(lines, "python")
    setup(bufnr)
    local ok, err = pcall(fn, bufnr)
    vim.api.nvim_buf_delete(bufnr, { force = true })
    if not ok then
      error(err)
    end
  end

  it("converts the model's 4-space indent to the buffer's 2-space indent", function()
    with_buffer({ "def f():", "    pass" }, function(bufnr)
      vim.api.nvim_set_option_value("expandtab", true, { buf = bufnr })
      vim.api.nvim_set_option_value("shiftwidth", 2, { buf = bufnr })
    end, function(bufnr)
      local out = agent.reindent({
        "totals = {}",
        "    for row in rows:",
        "        totals[row] = 1",
        "    return totals",
      }, bufnr, "  ")

      -- The model's shallowest continuation line (4) is the same block level
      -- as the line the cursor is on, so it anchors to base_indent rather than
      -- base + one level. Verified against real output: completing inside a
      -- body at indent 4, the model emits 4 for that body, not 8.
      expect.same(out, {
        "totals = {}",
        "  for row in rows:", -- base "  ", same level as the cursor line
        "    totals[row] = 1", -- base + one 2-space level
        "  return totals",
      })
    end)
  end)

  it("uses tabs when the buffer uses tabs", function()
    with_buffer({ "def f():" }, function(bufnr)
      vim.api.nvim_set_option_value("expandtab", false, { buf = bufnr })
      vim.api.nvim_set_option_value("tabstop", 4, { buf = bufnr })
    end, function(bufnr)
      -- One continuation line, so it is the shallowest: it lands at the base.
      local out = agent.reindent({ "x = 1", "    y = 2" }, bufnr, "\t")
      expect.equal(out[2], "\ty = 2", "anchored to the cursor level, as a tab")

      -- Two levels in the model's output map to base + one unit.
      local nested = agent.reindent({ "x = 1", "    y = 2", "        z = 3" }, bufnr, "\t")
      expect.equal(nested[3], "\t\tz = 3", "deeper line gets an extra tab")
    end)
  end)

  it("leaves the first line untouched - it continues the cursor line", function()
    with_buffer({ "def f():" }, function() end, function(bufnr)
      local out = agent.reindent({ "   spaced", "    second" }, bufnr, "  ")
      expect.equal(out[1], "   spaced")
    end)
  end)

  it("drops trailing blank lines", function()
    with_buffer({ "def f():" }, function() end, function(bufnr)
      local out = agent.reindent({ "a = 1", "    b = 2", "", "  " }, bufnr, "")
      expect.equal(#out, 2)
    end)
  end)

  it("is a no-op for a single line", function()
    with_buffer({ "def f():" }, function() end, function(bufnr)
      expect.same(agent.reindent({ "only" }, bufnr, "    "), { "only" })
    end)
  end)
end)

describe("multi-line completions", function()
  it("is single-line by default", function()
    config.setup({
      filetypes = { "python" },
      providers = { "local_llm" },
      local_llm = { enabled = true },
      suggestions = { minimum_confidence = 0 },
    })
    providers.initialize()
    local record = stub("first = 1\nsecond = 2")

    local out
    generator.generate(
      ctx({
        "import os",
        "import csv",
        "",
        "def load_orders(path):",
        "    with open(path) as fh:",
        "        x = 1",
      }, 6, 13),
      function(_, s)
        out = s
      end
    )

    expect.truthy(vim.tbl_contains(record.bodies[1].options.stop, "\n"), "newline stop keeps it fast")
    expect.equal(out[1].fix.kind, "insert")
    expect.equal(#out[1].fix.replacement, 1, "only the first line is applied")

    llm.request = nil
    config.reset()
  end)

  it("inserts every line when multiline is enabled", function()
    config.setup({
      filetypes = { "python" },
      providers = { "local_llm" },
      local_llm = { enabled = true, multiline = true },
      suggestions = { minimum_confidence = 0 },
    })
    providers.initialize()
    local record = stub("totals = {}\n    for row in rows:\n        totals[row] = 1\n")

    local out
    generator.generate(
      ctx({
        "import os",
        "import csv",
        "",
        "def totals_by_customer(rows):",
        "    ",
      }, 5, 4),
      function(_, s)
        out = s
      end
    )

    expect.falsy(vim.tbl_contains(record.bodies[1].options.stop, "\n"), "the newline stop must be dropped")
    expect.equal(record.bodies[1].options.num_predict, 96, "multiline uses the larger token budget")

    expect.equal(out[1].fix.kind, "insert_lines")
    expect.equal(#out[1].fix.replacement, 3, "trailing blank dropped")
    expect.matches(out[1].title, "Complete 3 lines")
    expect.matches(out[1].reason, "re%-indented")

    llm.request = nil
    config.reset()
  end)

  it("applies a multi-line completion to a real buffer as one undo step", function()
    local path = vim.fn.tempname() .. ".py"
    vim.fn.writefile({ "import csv", "", "def totals_by_customer(rows):", "    " }, path)
    vim.cmd("edit " .. path)
    local bufnr = vim.api.nvim_get_current_buf()
    vim.api.nvim_set_option_value("filetype", "python", { buf = bufnr })
    vim.api.nvim_set_option_value("expandtab", true, { buf = bufnr })
    vim.api.nvim_set_option_value("shiftwidth", 4, { buf = bufnr })

    pair.setup({
      filetypes = { "python" },
      providers = { "local_llm" },
      local_llm = { enabled = true, multiline = true },
      suggestions = { minimum_confidence = 0 },
      ui = { auto_open = true },
      auto_trigger = false,
    })
    providers.initialize()
    stub("out = {}\n    for row in rows:\n        out[row] = 1\n    return out")

    vim.api.nvim_win_set_cursor(0, { 4, 4 })
    local before = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)

    pair.analyze(bufnr)
    agent.accept()

    local after = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
    expect.same(after, {
      "import csv",
      "",
      "def totals_by_customer(rows):",
      "    out = {}",
      "    for row in rows:",
      "        out[row] = 1",
      "    return out",
    })

    vim.cmd("undo")
    expect.same(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false), before, "one undo restores everything")

    ui.close()
    llm.request = nil
    pair.detach(bufnr)
    vim.cmd("bwipeout! " .. bufnr)
    vim.fn.delete(path)
    config.reset()
  end)
end)

describe("indentation of an inserted completion", function()
  it("uses the buffer's indentation, not the model's guess", function()
    -- Completing at column 0 of a blank line inside a body indented 4, the
    -- model emitted 8 spaces. Python rejects that outright.
    pair.setup({
      filetypes = { "python" },
      providers = { "local_llm" },
      local_llm = { enabled = true, multiline = false },
      suggestions = { minimum_confidence = 0 },
      ui = { auto_open = false },
      auto_trigger = false,
    })
    providers.initialize()
    stub("        return _legacy_total(rows)")

    local bufnr = t.make_buffer({
      "import csv",
      "import json",
      "",
      "def totals_by_customer(path):",
      "    rows = load_rows(path)",
      "",
    }, "python")
    vim.api.nvim_set_option_value("expandtab", true, { buf = bufnr })
    vim.api.nvim_set_option_value("shiftwidth", 4, { buf = bufnr })
    vim.api.nvim_set_current_buf(bufnr)
    vim.api.nvim_win_set_cursor(0, { 6, 0 })

    pair.analyze(bufnr)
    local suggestion = state.get_suggestions(bufnr)[1]
    expect.truthy(suggestion and suggestion.fix, "a completion was produced")

    agent.apply_fix(bufnr, suggestion.fix)
    expect.equal(
      vim.api.nvim_buf_get_lines(bufnr, 5, 6, false)[1],
      "    return _legacy_total(rows)",
      "four spaces, matching the body - not the model's eight"
    )

    llm.request = nil
    pair.detach(bufnr)
    vim.api.nvim_buf_delete(bufnr, { force = true })
    config.reset()
  end)

  it("indents continuation lines too, not just the first", function()
    -- An earlier take inserted `totals = ...` at the right depth and
    -- `return totals` at column 0, because only line 1 was corrected.
    pair.setup({
      filetypes = { "python" },
      providers = { "local_llm" },
      local_llm = { enabled = true, multiline = true },
      suggestions = { minimum_confidence = 0 },
      ui = { auto_open = false },
      auto_trigger = false,
    })
    providers.initialize()
    stub("totals = summarise(rows)\nreturn totals")

    local bufnr = t.make_buffer({
      "import csv",
      "import json",
      "",
      "def totals_by_customer(path):",
      "    rows = load_rows(path)",
      "",
    }, "python")
    vim.api.nvim_set_option_value("expandtab", true, { buf = bufnr })
    vim.api.nvim_set_option_value("shiftwidth", 4, { buf = bufnr })
    vim.api.nvim_set_current_buf(bufnr)
    vim.api.nvim_win_set_cursor(0, { 6, 0 })

    pair.analyze(bufnr)
    local suggestion = state.get_suggestions(bufnr)[1]
    expect.truthy(suggestion and suggestion.fix)

    agent.apply_fix(bufnr, suggestion.fix)
    local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
    expect.equal(lines[6], "    totals = summarise(rows)", "first line indented")
    expect.equal(lines[7], "    return totals", "continuation indented to the same body, not column 0")

    llm.request = nil
    pair.detach(bufnr)
    vim.api.nvim_buf_delete(bufnr, { force = true })
    config.reset()
  end)

  it("does not double the indent when the blank line already has some", function()
    -- `o` auto-indents, so the cursor sits at column 4 on a whitespace-only
    -- line. The buffer supplies those 4 columns; the model supplies 4 of its
    -- own. Adding both produced an 8-space body inside a 4-space function.
    pair.setup({
      filetypes = { "python" },
      providers = { "local_llm" },
      local_llm = { enabled = true, multiline = true },
      suggestions = { minimum_confidence = 0 },
      ui = { auto_open = false },
      auto_trigger = false,
    })
    providers.initialize()
    stub("    revenue = {}\n    for row in rows:\n        revenue[row] = 1\n    return revenue")

    local bufnr = t.make_buffer({
      "import csv",
      "import json",
      "",
      "def revenue_by_region(path):",
      "    rows = load_rows(path)",
      "    ",
    }, "python")
    vim.api.nvim_set_option_value("expandtab", true, { buf = bufnr })
    vim.api.nvim_set_option_value("shiftwidth", 4, { buf = bufnr })
    vim.api.nvim_set_current_buf(bufnr)
    vim.api.nvim_win_set_cursor(0, { 6, 4 })

    pair.analyze(bufnr)
    local suggestion = state.get_suggestions(bufnr)[1]
    expect.truthy(suggestion and suggestion.fix)

    agent.apply_fix(bufnr, suggestion.fix)
    local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
    expect.equal(lines[6], "    revenue = {}", "four, not eight")
    expect.equal(lines[7], "    for row in rows:")
    expect.equal(lines[8], "        revenue[row] = 1", "one level deeper, relative to four")
    expect.equal(lines[9], "    return revenue")

    llm.request = nil
    pair.detach(bufnr)
    vim.api.nvim_buf_delete(bufnr, { force = true })
    config.reset()
  end)

  it("anchors to line 1 when the model indented it too", function()
    -- Completing from column 0, the model writes absolute indentation for
    -- every line including the first. Anchoring to the minimum of the
    -- continuation lines instead pushed the body a level too deep.
    local bufnr = t.make_buffer({ "def f():", "" }, "python")
    vim.api.nvim_set_option_value("expandtab", true, { buf = bufnr })
    vim.api.nvim_set_option_value("shiftwidth", 4, { buf = bufnr })

    local out = indent.reindent({
      "    rows = load_rows(path)",
      "",
      "    revenue = {}",
      "    for row in rows:",
      "        region = row['region']",
    }, bufnr, "    ", true)

    expect.equal(out[1], "    rows = load_rows(path)", "line 1 untouched; the caller places it")
    expect.equal(out[3], "    revenue = {}", "same level as line 1, not one deeper")
    expect.equal(out[4], "    for row in rows:")
    expect.equal(out[5], "        region = row['region']", "genuinely nested, so one deeper")

    -- Mid-line, line 1 has no meaningful indent and must not be the anchor.
    local midline = indent.reindent({
      "totals = {}",
      "    for row in rows:",
      "        totals[row] = 1",
    }, bufnr, "    ", false)
    expect.equal(midline[2], "    for row in rows:", "continuation stays at the body level")
    expect.equal(midline[3], "        totals[row] = 1")

    vim.api.nvim_buf_delete(bufnr, { force = true })
  end)

  it("stops at module level when completing on a blank line", function()
    -- The model ran past the function and emitted `if __name__ == "__main__":`
    -- at column 0. The truncation that exists for this only ran when the
    -- CURSOR line was indented - and on a fresh blank line it is not. The
    -- stray column-0 line then became the minimum indent and dragged the whole
    -- block a level deeper, producing an IndentationError.
    pair.setup({
      filetypes = { "python" },
      providers = { "local_llm" },
      local_llm = { enabled = true, multiline = true },
      suggestions = { minimum_confidence = 0 },
      ui = { auto_open = false },
      auto_trigger = false,
    })
    providers.initialize()
    stub(
      "    rows = load_rows(path)\n    totals = {}\n    return totals\n\n\n"
        .. "if __name__ == '__main__':\n    print(totals)"
    )

    local bufnr = t.make_buffer({
      "import csv",
      "",
      "def revenue_by_region(path):",
      "",
    }, "python")
    vim.api.nvim_set_option_value("expandtab", true, { buf = bufnr })
    vim.api.nvim_set_option_value("shiftwidth", 4, { buf = bufnr })
    vim.api.nvim_set_current_buf(bufnr)
    vim.api.nvim_win_set_cursor(0, { 4, 0 })

    pair.analyze(bufnr)
    local suggestion = state.get_suggestions(bufnr)[1]
    expect.truthy(suggestion and suggestion.fix)

    local text = table.concat(suggestion.fix.replacement, "\n")
    expect.falsy(text:match("__main__"), "module-level code is not part of this function")

    agent.apply_fix(bufnr, suggestion.fix)
    local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
    expect.equal(lines[4], "    rows = load_rows(path)", "body at four, not eight")
    expect.equal(lines[5], "    totals = {}")
    expect.equal(lines[6], "    return totals")

    llm.request = nil
    pair.detach(bufnr)
    vim.api.nvim_buf_delete(bufnr, { force = true })
    config.reset()
  end)

  it("keeps a block the model wrote entirely at column 0", function()
    -- The opposite case: if the model's own first line is at column 0, then
    -- column 0 is its body level and truncating there would discard
    -- everything.
    pair.setup({
      filetypes = { "python" },
      providers = { "local_llm" },
      local_llm = { enabled = true, multiline = true },
      suggestions = { minimum_confidence = 0 },
      ui = { auto_open = false },
      auto_trigger = false,
    })
    providers.initialize()
    stub("totals = {}\nreturn totals")

    -- Padded past min_context_chars: a short fixture makes the provider
    -- decline, and the failure looks like a bug in the code under test.
    local bufnr = t.make_buffer({ "import csv", "import json", "", "def totals_for(rows):", "" }, "python")
    vim.api.nvim_set_option_value("expandtab", true, { buf = bufnr })
    vim.api.nvim_set_option_value("shiftwidth", 4, { buf = bufnr })
    vim.api.nvim_set_current_buf(bufnr)
    vim.api.nvim_win_set_cursor(0, { 5, 0 })

    pair.analyze(bufnr)
    local suggestion = state.get_suggestions(bufnr)[1]
    expect.truthy(suggestion and suggestion.fix, "a completion was produced")
    agent.apply_fix(bufnr, suggestion.fix)
    local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
    expect.equal(lines[5], "    totals = {}")
    expect.equal(lines[6], "    return totals", "both lines kept, both indented")

    llm.request = nil
    pair.detach(bufnr)
    vim.api.nvim_buf_delete(bufnr, { force = true })
    config.reset()
  end)

  it("indents one level deeper after a line that opens a block", function()
    local bufnr = t.make_buffer({ "def f():", "" }, "python")
    vim.api.nvim_set_option_value("expandtab", true, { buf = bufnr })
    vim.api.nvim_set_option_value("shiftwidth", 4, { buf = bufnr })
    expect.equal(indent.for_blank_line(bufnr, 2), "    ", "a `:` opens a block")
    vim.api.nvim_buf_delete(bufnr, { force = true })
  end)

  it("keeps the level after a plain statement", function()
    local bufnr = t.make_buffer({ "def f():", "    x = 1", "" }, "python")
    vim.api.nvim_set_option_value("expandtab", true, { buf = bufnr })
    vim.api.nvim_set_option_value("shiftwidth", 4, { buf = bufnr })
    expect.equal(indent.for_blank_line(bufnr, 3), "    ", "same level, not deeper")
    vim.api.nvim_buf_delete(bufnr, { force = true })
  end)
end)

describe("completion starting on a new line", function()
  it("stays applyable when the model's first line is blank", function()
    -- Cursor at the end of a non-empty line: the model's first token is a
    -- newline. Judging on lines[1] alone discarded the whole block.
    pair.setup({
      filetypes = { "python" },
      providers = { "local_llm" },
      local_llm = { enabled = true, multiline = true },
      suggestions = { minimum_confidence = 0 },
      ui = { auto_open = false },
      auto_trigger = false,
    })
    providers.initialize()
    stub("\n    totals = {}\n    for row in rows:\n        totals[row] = 1\n    return totals")

    local bufnr = t.make_buffer({
      "import csv",
      "import json",
      "",
      "def totals_by_customer(rows):",
      "    rows = load_rows(path)",
    }, "python")
    vim.api.nvim_set_option_value("expandtab", true, { buf = bufnr })
    vim.api.nvim_set_option_value("shiftwidth", 4, { buf = bufnr })
    vim.api.nvim_set_current_buf(bufnr)
    vim.api.nvim_win_set_cursor(0, { 5, 25 })

    pair.analyze(bufnr)
    local suggestion = state.get_suggestions(bufnr)[1]

    expect.truthy(suggestion, "a suggestion was produced")
    expect.truthy(suggestion.fix, "it must be applyable, not merely visible")
    expect.matches(suggestion.title, "totals = {}", "the title shows the first line with content, not a blank")

    -- The blank first line is preserved: it is what starts a new line.
    expect.equal(suggestion.fix.replacement[1], "", "leading newline kept")

    agent.apply_fix(bufnr, suggestion.fix)
    local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
    expect.equal(lines[5], "    rows = load_rows(path)", "the cursor line is not welded to the block")
    expect.equal(lines[6], "    totals = {}")

    llm.request = nil
    pair.detach(bufnr)
    vim.api.nvim_buf_delete(bufnr, { force = true })
    config.reset()
  end)
end)

describe("selection default", function()
  it("starts on the first suggestion that can be applied", function()
    -- Completions sort after advisory rules, so a default of 1 made `apply`
    -- jump to a line rather than insert code.
    ui.state.suggestions = {}
    ui.state.cursor = 1
    ui.show_recommendations({
      { title = "Nested loop", rule = "R013", severity = "warning", lnum = 3 },
      { title = "6 parameters", rule = "R011", severity = "info", lnum = 5 },
      { title = "Complete: return x", rule = "LLM", severity = "hint", lnum = 9, fix = { kind = "insert" } },
    }, vim.api.nvim_get_current_buf())

    expect.equal(ui.state.cursor, 3, "the completion is the only applyable entry")
    expect.truthy(ui.current_suggestion().fix, "apply has something to act on")
    ui.close()
  end)

  it("leaves a selection the user already made alone", function()
    ui.state.suggestions = {}
    ui.state.cursor = 1
    ui.show_recommendations({
      { title = "a", rule = "R1", severity = "info", lnum = 1 },
      { title = "b", rule = "R2", severity = "info", lnum = 2, fix = { kind = "insert" } },
    }, vim.api.nvim_get_current_buf())
    expect.equal(ui.state.cursor, 2)

    -- User moves back to the first entry, then a re-analysis arrives.
    ui.state.cursor = 1
    ui.show_recommendations({
      { title = "a", rule = "R1", severity = "info", lnum = 1 },
      { title = "b", rule = "R2", severity = "info", lnum = 2, fix = { kind = "insert" } },
    }, vim.api.nvim_get_current_buf())
    expect.equal(ui.state.cursor, 1, "an existing list must not have the cursor yanked away")
    ui.close()
  end)

  it("falls back to the first entry when nothing is applyable", function()
    ui.state.suggestions = {}
    ui.state.cursor = 1
    ui.show_recommendations({
      { title = "a", rule = "R1", severity = "info", lnum = 1 },
      { title = "b", rule = "R2", severity = "info", lnum = 2 },
    }, vim.api.nvim_get_current_buf())
    expect.equal(ui.state.cursor, 1)
    ui.close()
  end)
end)

describe("preview matches insertion", function()
  it("previews exactly what gets inserted", function()
    -- The panel and the buffer must agree. They disagreed because re-indenting
    -- was meant to happen on apply - where it was never actually wired up.
    pair.setup({
      filetypes = { "python" },
      providers = { "local_llm" },
      local_llm = { enabled = true, multiline = true },
      suggestions = { minimum_confidence = 0 },
      ui = { auto_open = true, width = 80 },
      auto_trigger = false,
    })
    providers.initialize()
    -- Absolute indentation, as the real model emits it.
    stub("return {\n        'total': sum(rows),\n        'count': len(rows)\n    }")

    local bufnr = t.make_buffer({
      "import csv",
      "import json",
      "",
      "def totals_by_customer(rows):",
      "    ",
    }, "python")
    -- Pin the indentation style: inheriting the ambient default made the
    -- expected text depend on the environment running the suite.
    vim.api.nvim_set_option_value("expandtab", true, { buf = bufnr })
    vim.api.nvim_set_option_value("shiftwidth", 4, { buf = bufnr })
    vim.api.nvim_set_current_buf(bufnr)
    vim.api.nvim_win_set_cursor(0, { 5, 4 })

    pair.analyze(bufnr)

    local suggestion = state.get_suggestions(bufnr)[1]
    local previewed = {}
    for _, line in ipairs(vim.api.nvim_buf_get_lines(ui.state.buf, 0, -1, false)) do
      local body = line:match("^      | (.*)$")
      if body then
        table.insert(previewed, body)
      end
    end

    expect.same(previewed, suggestion.fix.replacement, "the panel shows the fix verbatim")

    agent.apply_fix(bufnr, suggestion.fix)
    local inserted = vim.list_slice(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false), 5)

    -- What was previewed is what landed, normalised to the buffer.
    expect.same(inserted, {
      "    return {",
      "        'total': sum(rows),",
      "        'count': len(rows)",
      "    }",
    })
    expect.equal(table.concat(vim.list_slice(previewed, 2), "\n"), table.concat(vim.list_slice(inserted, 2), "\n"))

    ui.close()
    llm.request = nil
    pair.detach(bufnr)
    vim.api.nvim_buf_delete(bufnr, { force = true })
    config.reset()
  end)
end)

describe("panel preview", function()
  it("shows every line of a multi-line completion before it is applied", function()
    pair.setup({
      filetypes = { "python" },
      providers = { "local_llm" },
      local_llm = { enabled = true, multiline = true },
      suggestions = { minimum_confidence = 0 },
      ui = { auto_open = true, width = 70 },
      auto_trigger = false,
    })
    providers.initialize()
    stub("out = {}\n    for row in rows:\n        out[row] = 1\n    return out")

    local bufnr = t.make_buffer({
      "import csv",
      "",
      "def totals_by_customer(rows):",
      "    ",
    }, "python")
    vim.api.nvim_set_current_buf(bufnr)
    vim.api.nvim_win_set_cursor(0, { 4, 4 })

    pair.analyze(bufnr)
    local shown = table.concat(vim.api.nvim_buf_get_lines(ui.state.buf, 0, -1, false), "\n")

    -- Every proposed line must be visible, not just the first.
    expect.matches(shown, "out = {}")
    expect.matches(shown, "for row in rows:")
    expect.matches(shown, "out%[row%] = 1")
    expect.matches(shown, "return out")

    ui.close()
    llm.request = nil
    pair.detach(bufnr)
    vim.api.nvim_buf_delete(bufnr, { force = true })
    config.reset()
  end)

  it("caps the preview and says how much was elided", function()
    pair.setup({
      filetypes = { "python" },
      providers = { "local_llm" },
      local_llm = { enabled = true, multiline = true },
      suggestions = { minimum_confidence = 0 },
      ui = { auto_open = true, width = 70, preview_lines = 3 },
      auto_trigger = false,
    })
    providers.initialize()
    stub("a = 1\n    b = 2\n    c = 3\n    d = 4\n    e = 5")

    local bufnr = t.make_buffer({
      "import csv",
      "import json",
      "",
      "def totals_by_customer(rows):",
      "    ",
    }, "python")
    vim.api.nvim_set_current_buf(bufnr)
    vim.api.nvim_win_set_cursor(0, { 5, 4 })

    pair.analyze(bufnr)
    local shown = table.concat(vim.api.nvim_buf_get_lines(ui.state.buf, 0, -1, false), "\n")

    expect.matches(shown, "a = 1")
    expect.matches(shown, "2 more line")
    expect.falsy(shown:match("e = 5"), "beyond the cap it is elided, not hidden silently")

    ui.close()
    llm.request = nil
    pair.detach(bufnr)
    vim.api.nvim_buf_delete(bufnr, { force = true })
    config.reset()
  end)
end)

describe("timeouts scale with the generation mode", function()
  it("uses the multiline deadline when multiline is on", function()
    config.setup({ local_llm = { enabled = true, timeout_ms = 1500, multiline_timeout_ms = 6000, multiline = true } })
    llm._ready = true
    expect.equal(llm.current_timeout(), 6000, "a 1.5s deadline guarantees a timeout on a 2s generation")

    config.setup({ local_llm = { enabled = true, timeout_ms = 1500, multiline = false } })
    expect.equal(llm.current_timeout(), 1500, "single line keeps the tight deadline")

    config.reset()
  end)

  it("still prefers the cold deadline before the model has answered", function()
    config.setup({ local_llm = { enabled = true, multiline = true, cold_timeout_ms = 20000 } })
    llm._ready = false
    expect.equal(llm.current_timeout(), 20000)
    config.reset()
  end)
end)

describe("graph summary in the prompt", function()
  it("lists the file's functions so the model can call them", function()
    config.setup({
      filetypes = { "lua" },
      providers = { "local_llm" },
      local_llm = { enabled = true },
      suggestions = { minimum_confidence = 0 },
    })
    providers.initialize()
    local record = stub("x")

    local bufnr = t.make_buffer({
      "local function compute_total(items)",
      "  return #items",
      "end",
      "",
      "local function render(total)",
      "  return tostring(total)",
      "end",
      "",
      "local function main()",
      "  local t = ",
      "end",
    }, "lua")

    local context = require("pair.core.context_builder").capture(bufnr)
    generator.generate(context, function() end)

    local sent = record.bodies[1].prompt
    expect.matches(sent, "functions in this file", "the summary is present")
    expect.matches(sent, "compute_total", "and names a real function")

    require("pair.core.graph").forget(bufnr)
    vim.api.nvim_buf_delete(bufnr, { force = true })
    llm.request = nil
    config.reset()
  end)

  it("can be switched off", function()
    config.setup({
      filetypes = { "lua" },
      providers = { "local_llm" },
      local_llm = { enabled = true, include_graph = false },
      suggestions = { minimum_confidence = 0 },
    })
    providers.initialize()
    local record = stub("x")

    local bufnr = t.make_buffer({ "local function a() end", "local function b() local x = ", "end" }, "lua")
    generator.generate(require("pair.core.context_builder").capture(bufnr), function() end)

    expect.falsy(record.bodies[1].prompt:match("functions in this file"))

    require("pair.core.graph").forget(bufnr)
    vim.api.nvim_buf_delete(bufnr, { force = true })
    llm.request = nil
    config.reset()
  end)
end)
