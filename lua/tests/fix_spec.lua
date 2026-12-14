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
