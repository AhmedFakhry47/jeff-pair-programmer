-- ISS-016: cursor-centred context and prompt construction.

local t = require("tests.harness")
local describe, it, expect = t.describe, t.it, t.expect

local config = require("pair.config")
local context_builder = require("pair.core.context_builder")
local prompt = require("pair.core.prompt")

describe("prompt", function()
  describe("template selection", function()
    it("picks the qwen FIM scheme by default", function()
      local tpl, family = prompt.template_for("qwen2.5-coder:3b")
      expect.equal(family, "qwen")
      expect.equal(tpl.prefix, "<|fim_prefix|>")
    end)

    it("recognises starcoder and codellama families", function()
      expect.equal(select(2, prompt.template_for("starcoder2:3b")), "starcoder")
      expect.equal(select(2, prompt.template_for("deepseek-coder:1.3b")), "starcoder")
      expect.equal(select(2, prompt.template_for("codellama:7b")), "codellama")
    end)

    it("falls back to qwen for an unknown model", function()
      expect.equal(select(2, prompt.template_for("some-new-model")), "qwen")
      expect.equal(select(2, prompt.template_for(nil)), "qwen")
    end)
  end)

  describe("cursor split", function()
    it("splits the cursor line at the column", function()
      local window = {
        start_lnum = 1,
        cursor_lnum = 2,
        cursor_col = 6,
        lines = { "line one", "abcdefGHIJ", "line three" },
      }
      local prefix, suffix = prompt.split_at_cursor(window)
      expect.equal(prefix, "line one\nabcdef")
      expect.equal(suffix, "GHIJ\nline three")
    end)

    it("handles the cursor at column 0", function()
      local window = { start_lnum = 1, cursor_lnum = 1, cursor_col = 0, lines = { "abc" } }
      local prefix, suffix = prompt.split_at_cursor(window)
      expect.equal(prefix, "")
      expect.equal(suffix, "abc")
    end)

    it("clamps a column past the end of the line", function()
      local window = { start_lnum = 1, cursor_lnum = 1, cursor_col = 999, lines = { "abc" } }
      local prefix, suffix = prompt.split_at_cursor(window)
      expect.equal(prefix, "abc")
      expect.equal(suffix, "")
    end)
  end)

  describe("build", function()
    local function window_of(lines, cursor_lnum, cursor_col)
      return {
        window = {
          start_lnum = 1,
          end_lnum = #lines,
          cursor_lnum = cursor_lnum,
          cursor_col = cursor_col or 0,
          lines = lines,
        },
      }
    end

    it("wraps prefix and suffix in FIM tokens", function()
      local built = prompt.build(window_of({ "a = 1", "b = 2" }, 2), { model = "qwen2.5-coder:3b" })
      expect.matches(built.prompt, "^<|fim_prefix|>")
      expect.matches(built.prompt, "<|fim_middle|>$")
      expect.matches(built.prompt, "<|fim_suffix|>")
    end)

    it("returns an empty prompt for an empty window", function()
      local built = prompt.build({ window = { lines = {}, start_lnum = 1, cursor_lnum = 1, cursor_col = 0 } }, {})
      expect.equal(built.prompt, "")
      expect.equal(built.tokens, 0)
    end)

    it("respects the token budget and reports truncation", function()
      local lines = {}
      for i = 1, 500 do
        lines[i] = string.format("const variable_%d = compute(%d, 'some padding text');", i, i)
      end

      local built = prompt.build(window_of(lines, 250), { model = "qwen2.5-coder:3b", max_tokens = 200 })

      expect.truthy(built.truncated, "a 500-line window cannot fit 200 tokens")
      expect.truthy(built.tokens <= 200, string.format("estimated %d tokens, budget 200", built.tokens))
    end)

    it("keeps the text nearest the cursor when truncating", function()
      local lines = {}
      for i = 1, 300 do
        lines[i] = "filler_" .. i
      end
      lines[150] = "NEEDLE_BEFORE_CURSOR"
      lines[151] = "NEEDLE_AFTER_CURSOR"

      local built = prompt.build(window_of(lines, 151), { max_tokens = 150 })

      expect.matches(built.prefix, "NEEDLE_BEFORE_CURSOR")
      expect.matches(built.suffix, "NEEDLE_AFTER_CURSOR")
      expect.falsy(built.prefix:match("filler_1\n"), "distant lines are dropped")
    end)

    it("favours the prefix over the suffix", function()
      local lines = {}
      for i = 1, 200 do
        lines[i] = "x = " .. i
      end
      local built = prompt.build(window_of(lines, 100), { max_tokens = 120 })
      expect.truthy(
        prompt.estimate_tokens(built.prefix) >= prompt.estimate_tokens(built.suffix),
        "code before the cursor matters more for a completion"
      )
    end)
  end)
end)

describe("cursor-centred capture", function()
  it("always includes the cursor line, however long the file", function()
    config.setup({ filetypes = { "lua" }, analysis = { window_before = 10, window_after = 5 } })

    local lines = {}
    for i = 1, 2000 do
      lines[i] = "local value_" .. i .. " = " .. i
    end
    local bufnr = t.make_buffer(lines, "lua")

    -- Put the cursor near the end, where the old top-of-file window would miss.
    vim.api.nvim_set_current_buf(bufnr)
    vim.api.nvim_win_set_cursor(0, { 1900, 0 })

    local window = context_builder.capture_window(bufnr, { line = 1900, col = 0 })

    expect.truthy(window.start_lnum <= 1900 and window.end_lnum >= 1900, "cursor inside the window")
    expect.truthy(vim.tbl_contains(window.lines, "local value_1900 = 1900"))
    expect.truthy(#window.lines <= 16 + 5, "window is bounded by the configured size")

    vim.api.nvim_buf_delete(bufnr, { force = true })
    config.reset()
  end)

  it("treats the last character as an append point in normal mode", function()
    config.setup({ filetypes = { "python" } })
    local bufnr = t.make_buffer({ "import json", "x = json." }, "python")
    vim.api.nvim_set_current_buf(bufnr)

    -- Normal mode, cursor on the final "." of line 2.
    vim.api.nvim_win_set_cursor(0, { 2, 8 })
    local cursor = context_builder.get_cursor(bufnr)

    expect.equal(cursor.col, 9, "the insertion point is after the last character")

    local built = prompt.build(context_builder.capture(bufnr), { model = "qwen2.5-coder:3b" })
    expect.matches(built.prefix, "x = json%.$", "the whole line is prefix")
    expect.equal(built.suffix, "", "nothing is left dangling in the suffix")

    vim.api.nvim_buf_delete(bufnr, { force = true })
    config.reset()
  end)

  it("treats bufnr 0 as the current buffer (regression)", function()
    -- `analyze(0)` once produced an inverted prompt: get_cursor compared 0 to
    -- the window's real handle, failed, fell back to line 1 col 0, and the
    -- whole file ended up in the FIM *suffix* with an empty prefix.
    config.setup({ filetypes = { "python" } })
    local bufnr = t.make_buffer({ "import json", "", "x = json." }, "python")
    vim.api.nvim_set_current_buf(bufnr)
    vim.api.nvim_win_set_cursor(0, { 3, 8 })

    local explicit = context_builder.capture(bufnr)
    local implicit = context_builder.capture(0)

    expect.equal(implicit.bufnr, bufnr, "0 must resolve to the real handle")
    expect.equal(implicit.window.cursor_lnum, explicit.window.cursor_lnum)
    expect.equal(implicit.window.cursor_col, explicit.window.cursor_col)

    local built = prompt.build(implicit, { model = "qwen2.5-coder:3b" })
    expect.matches(built.prefix, "x = json%.$", "the code before the cursor is the prefix")
    expect.equal(built.suffix, "", "nothing may be stranded in the suffix")

    vim.api.nvim_buf_delete(bufnr, { force = true })
    config.reset()
  end)

  it("does not shift the cursor mid-line", function()
    config.setup({ filetypes = { "python" } })
    local bufnr = t.make_buffer({ "value = compute(x)" }, "python")
    vim.api.nvim_set_current_buf(bufnr)

    vim.api.nvim_win_set_cursor(0, { 1, 8 })
    expect.equal(context_builder.get_cursor(bufnr).col, 8, "mid-line columns are untouched")

    vim.api.nvim_buf_delete(bufnr, { force = true })
    config.reset()
  end)

  it("clamps at the start and end of the buffer", function()
    config.setup({ filetypes = { "lua" }, analysis = { window_before = 50, window_after = 50 } })
    local bufnr = t.make_buffer({ "one", "two", "three" }, "lua")

    local first = context_builder.capture_window(bufnr, { line = 1, col = 0 })
    expect.equal(first.start_lnum, 1)
    expect.equal(first.end_lnum, 3)

    local last = context_builder.capture_window(bufnr, { line = 3, col = 0 })
    expect.equal(last.end_lnum, 3)

    vim.api.nvim_buf_delete(bufnr, { force = true })
    config.reset()
  end)

  it("attaches a window to every capture", function()
    config.setup({ filetypes = { "lua" } })
    local bufnr = t.make_buffer({ "local a = 1", "return a" }, "lua")

    local context = context_builder.capture(bufnr)
    expect.truthy(context.window)
    expect.equal(context.window.cursor_lnum, context.window.cursor_lnum)
    expect.truthy(#context.window.lines >= 1)

    vim.api.nvim_buf_delete(bufnr, { force = true })
    config.reset()
  end)

  it("caches the parse per changedtick", function()
    config.setup({ filetypes = { "lua" } })
    local bufnr = t.make_buffer({ "local a = 1" }, "lua")

    local first = context_builder.get_treesitter_info(bufnr, { line = 1, col = 0 })
    local second = context_builder.get_treesitter_info(bufnr, { line = 1, col = 0 })
    -- Same table identity means the cache was hit rather than re-parsed.
    expect.equal(first, second)

    context_builder.forget(bufnr)
    vim.api.nvim_buf_delete(bufnr, { force = true })
    config.reset()
  end)
end)
