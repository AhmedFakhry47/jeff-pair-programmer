-- ISS-013: accepting a suggestion must actually change the code.

local t = require("tests.harness")
local describe, it, expect = t.describe, t.it, t.expect

local pair = require("pair")
local agent = require("pair.core.agent")
local ui = require("pair.ui.rendering_engine")
local config = require("pair.config")
local rules = require("pair.core.rules")

local function ctx(lines, language)
  return { buffer = { lines = lines, line_count = #lines }, metadata = { language = language } }
end

---Analyse a buffer and accept the suggestion matching `rule`.
local function accept_rule(bufnr, rule)
  pair.analyze(bufnr)
  for i, s in ipairs(ui.state.suggestions) do
    if s.rule == rule then
      ui.state.cursor = i
      agent.accept()
      return s
    end
  end
  error("no suggestion for " .. rule .. " was produced")
end

describe("fixes", function()
  describe("rule fix payloads", function()
    it("R001 carries a delete-line fix", function()
      local found = rules.debug_statements(ctx({ "const a = 1;", "console.log(a);" }, "javascript"))
      expect.equal(found[1].fix.kind, "delete_line")
      expect.equal(found[1].fix.start_lnum, 2)
      expect.same(found[1].fix.replacement, {})
    end)

    it("R004 carries a precise column range", function()
      local found = rules.loose_equality(ctx({ "if (a == b) {}" }, "javascript"))
      local fix = found[1].fix
      expect.equal(fix.kind, "replace")
      expect.equal(fix.start_col, 6, "0-indexed column of ==")
      expect.equal(fix.end_col, 8)
      expect.same(fix.replacement, { "===" })
    end)

    it("R004 handles != as well as ==", function()
      local found = rules.loose_equality(ctx({ "if (a != b) {}" }, "javascript"))
      expect.same(found[1].fix.replacement, { "!==" })
    end)

    it("R004 does not fire on <=, >= or ===", function()
      expect.equal(#rules.loose_equality(ctx({ "if (a <= b) {}" }, "javascript")), 0)
      expect.equal(#rules.loose_equality(ctx({ "if (a >= b) {}" }, "javascript")), 0)
      expect.equal(#rules.loose_equality(ctx({ "if (a === b) {}" }, "javascript")), 0)
      expect.equal(#rules.loose_equality(ctx({ "if (a !== b) {}" }, "javascript")), 0)
    end)

    it("rules without a mechanical fix carry none", function()
      expect.falsy(rules.unowned_todo(ctx({ "// TODO: x" }, "javascript"))[1].fix)
      expect.falsy(rules.risky_eval(ctx({ "eval(x)" }, "javascript"))[1].fix)
    end)
  end)

  describe("applying a fix", function()
    it("rewrites == to === in the buffer", function()
      pair.setup({ filetypes = { "javascript" }, ui = { auto_open = true } })
      local bufnr = t.make_buffer({ "function f(a, b) {", "  return a == b;", "}" }, "javascript")

      accept_rule(bufnr, "R004")

      expect.same(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false), {
        "function f(a, b) {",
        "  return a === b;",
        "}",
      })

      ui.close()
      pair.detach(bufnr)
      vim.api.nvim_buf_delete(bufnr, { force = true })
    end)

    it("deletes the whole line for a debug statement", function()
      pair.setup({ filetypes = { "javascript" }, ui = { auto_open = true } })
      local bufnr = t.make_buffer({ "const a = 1;", "console.log(a);", "return a;" }, "javascript")

      accept_rule(bufnr, "R001")

      expect.same(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false), { "const a = 1;", "return a;" })

      ui.close()
      pair.detach(bufnr)
      vim.api.nvim_buf_delete(bufnr, { force = true })
    end)

    it("deletes a debug statement on the final line", function()
      pair.setup({ filetypes = { "javascript" }, ui = { auto_open = true } })
      local bufnr = t.make_buffer({ "const a = 1;", "console.log(a);" }, "javascript")

      accept_rule(bufnr, "R001")

      expect.same(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false), { "const a = 1;" })

      ui.close()
      pair.detach(bufnr)
      vim.api.nvim_buf_delete(bufnr, { force = true })
    end)

    it("preserves columns on a line with multi-byte characters", function()
      pair.setup({ filetypes = { "javascript" }, ui = { auto_open = true } })
      local bufnr = t.make_buffer({ 'const emoji = "\u{1F600}\u{1F680}";', "if (emoji == null) {}" }, "javascript")

      accept_rule(bufnr, "R004")

      expect.same(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false), {
        'const emoji = "\u{1F600}\u{1F680}";',
        "if (emoji === null) {}",
      })

      ui.close()
      pair.detach(bufnr)
      vim.api.nvim_buf_delete(bufnr, { force = true })
    end)

    it("is a single undo step", function()
      pair.setup({ filetypes = { "javascript" }, ui = { auto_open = true } })

      -- A real (non-scratch) buffer is needed for undo history.
      local path = vim.fn.tempname() .. ".js"
      vim.fn.writefile({ "function f(a, b) {", "  return a == b;", "}" }, path)
      vim.cmd("edit " .. path)
      local bufnr = vim.api.nvim_get_current_buf()
      -- Filetype detection does not run under `nvim --headless -l`, so set it
      -- explicitly. This test is about undo history, not ftdetect.
      vim.api.nvim_set_option_value("filetype", "javascript", { buf = bufnr })

      local before = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
      accept_rule(bufnr, "R004")
      expect.equal(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)[2], "  return a === b;")

      vim.cmd("undo")
      expect.same(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false), before, "one undo restores the original")

      ui.close()
      pair.detach(bufnr)
      vim.cmd("bwipeout! " .. bufnr)
      vim.fn.delete(path)
    end)

    it("refuses to apply to a buffer that changed since analysis", function()
      pair.setup({ filetypes = { "javascript" }, ui = { auto_open = true } })
      local bufnr = t.make_buffer({ "function f(a, b) {", "  return a == b;", "}" }, "javascript")

      pair.analyze(bufnr)
      for i, s in ipairs(ui.state.suggestions) do
        if s.rule == "R004" then
          ui.state.cursor = i
        end
      end

      -- The user edits before accepting; recorded columns are now meaningless.
      vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { "const totally = 'different';" })
      agent.accept()

      expect.same(
        vim.api.nvim_buf_get_lines(bufnr, 0, -1, false),
        { "const totally = 'different';" },
        "the stale fix must not be applied"
      )

      ui.close()
      pair.detach(bufnr)
      vim.api.nvim_buf_delete(bufnr, { force = true })
    end)

    it("reject never modifies the buffer", function()
      pair.setup({ filetypes = { "javascript" }, ui = { auto_open = true } })
      local original = { "function f(a, b) {", "  return a == b;", "}" }
      local bufnr = t.make_buffer(vim.deepcopy(original), "javascript")

      pair.analyze(bufnr)
      agent.reject()

      expect.same(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false), original)

      ui.close()
      pair.detach(bufnr)
      vim.api.nvim_buf_delete(bufnr, { force = true })
    end)
  end)

  describe("panel labelling", function()
    it("marks fixable suggestions and offers apply", function()
      pair.setup({ filetypes = { "javascript" }, ui = { auto_open = true } })
      local bufnr = t.make_buffer({ "if (a == b) {}" }, "javascript")

      pair.analyze(bufnr)
      local lines = vim.api.nvim_buf_get_lines(ui.state.buf, 0, -1, false)
      local joined = table.concat(lines, "\n")

      expect.matches(joined, "%*%[W%]", "fixable rows are starred")
      expect.matches(joined, "apply", "footer offers apply when something is fixable")

      ui.close()
      pair.detach(bufnr)
      vim.api.nvim_buf_delete(bufnr, { force = true })
    end)

    it("offers only 'go to' when nothing is fixable", function()
      pair.setup({ filetypes = { "javascript" }, ui = { auto_open = true } })
      local bufnr = t.make_buffer({ "// TODO: no owner here" }, "javascript")

      pair.analyze(bufnr)
      local joined = table.concat(vim.api.nvim_buf_get_lines(ui.state.buf, 0, -1, false), "\n")

      expect.matches(joined, "go to")
      expect.falsy(joined:match("apply"), "must not promise apply for navigate-only suggestions")

      ui.close()
      pair.detach(bufnr)
      vim.api.nvim_buf_delete(bufnr, { force = true })
      config.reset()
    end)
  end)
end)

describe("panel rendering width", function()
  local ui = require("pair.ui.rendering_engine")

  ---@return string[] rendered lines
  local function render_at(width_cols, lines_in)
    pair.setup({
      filetypes = { "javascript" },
      ui = { auto_open = true, width = width_cols },
    })
    local bufnr = t.make_buffer(lines_in, "javascript")
    pair.analyze(bufnr)
    local rendered = vim.api.nvim_buf_get_lines(ui.state.buf, 0, -1, false)
    local width = vim.api.nvim_win_get_width(ui.state.win)
    ui.close()
    pair.detach(bufnr)
    vim.api.nvim_buf_delete(bufnr, { force = true })
    return rendered, width
  end

  local SAMPLE = {
    "function handleIncomingRequestPayload(request) {",
    "  console.log('a very long debug line that will not fit in a narrow panel', request);",
    "  if (request == null) { return; }",
    "}",
  }

  it("never emits a line wider than the panel", function()
    for _, cols in ipairs({ 24, 30, 40, 60, 100 }) do
      local rendered, width = render_at(cols, SAMPLE)
      for _, line in ipairs(rendered) do
        expect.truthy(
          vim.fn.strdisplaywidth(line) <= width,
          string.format("at width %d a line was %d cells: %q", width, vim.fn.strdisplaywidth(line), line)
        )
      end
    end
    config.reset()
  end)

  it("marks truncated text with an ellipsis", function()
    -- Default is ASCII, so the marker is "..." rather than the Unicode glyph:
    -- a font without U+2026 renders it as "?", which looks like a bug.
    local rendered = render_at(30, SAMPLE)
    expect.matches(table.concat(rendered, "\n"), "%.%.%.", "a cut must be visible, not silent")
    config.reset()
  end)

  it("emits no non-ASCII characters by default", function()
    local rendered = render_at(40, SAMPLE)
    for _, line in ipairs(rendered) do
      expect.falsy(line:find("[\128-\255]"), string.format("default rendering must be ASCII-only, got %q", line))
    end
    config.reset()
  end)

  it("uses the nicer glyphs when asked", function()
    pair.setup({ filetypes = { "javascript" }, ui = { auto_open = true, width = 30, glyphs = "unicode" } })
    local bufnr = t.make_buffer(SAMPLE, "javascript")
    pair.analyze(bufnr)
    local joined = table.concat(vim.api.nvim_buf_get_lines(ui.state.buf, 0, -1, false), "\n")

    expect.matches(joined, "…", "unicode mode uses the real ellipsis")

    ui.close()
    pair.detach(bufnr)
    vim.api.nvim_buf_delete(bufnr, { force = true })
    config.reset()
  end)

  it("keeps the keybinding footer complete, even when narrow", function()
    -- The footer is the one line a new user cannot afford to lose, so it
    -- degrades to shorter forms rather than being cut.
    for _, cols in ipairs({ 24, 30, 40, 80 }) do
      local rendered = render_at(cols, SAMPLE)
      local footer = rendered[#rendered]
      expect.falsy(footer:match("…"), string.format("footer was truncated at width %d: %q", cols, footer))
      -- Lua patterns have no alternation, so check the accepted wordings
      -- separately rather than with a bogus "a|b" pattern.
      expect.truthy(
        footer:match("close") or footer:match("quit"),
        string.format("the close key must always be shown, got %q at width %d", footer, cols)
      )
    end
    config.reset()
  end)

  it("never truncates away the rule id or confidence", function()
    local rendered = render_at(30, SAMPLE)
    local joined = table.concat(rendered, "\n")
    expect.matches(joined, "R001", "metadata lives on its own line so it survives")
    expect.matches(joined, "%d+%%", "confidence must survive truncation")
    config.reset()
  end)
end)

describe("applying from the code buffer", function()
  local ui = require("pair.ui.rendering_engine")

  it("applies without focusing the panel", function()
    pair.setup({ filetypes = { "javascript" }, ui = { auto_open = true } })
    local bufnr = t.make_buffer({ "function f(a, b) {", "  return a == b;", "}" }, "javascript")
    vim.api.nvim_set_current_buf(bufnr)

    pair.analyze(bufnr)
    for i, s in ipairs(ui.state.suggestions) do
      if s.rule == "R004" then
        ui.state.cursor = i
      end
    end

    -- Cursor stays in the code buffer, as it would when you press <leader>aa.
    expect.equal(vim.api.nvim_get_current_buf(), bufnr, "precondition: focused on code")
    agent.accept()

    expect.equal(vim.api.nvim_buf_get_lines(bufnr, 1, 2, false)[1], "  return a === b;")

    ui.close()
    pair.detach(bufnr)
    vim.api.nvim_buf_delete(bufnr, { force = true })
  end)

  it("registers the global apply/next/prev keymaps", function()
    pair.setup({ filetypes = { "javascript" } })
    for _, lhs in ipairs({ "<leader>aa", "<leader>aj", "<leader>ak" }) do
      local resolved = lhs:gsub("<leader>", vim.g.mapleader or "\\")
      expect.truthy(vim.fn.maparg(resolved, "n") ~= "", "expected a mapping for " .. lhs)
    end
    config.reset()
  end)
end)
