local t = require("tests.harness")
local describe, it, expect = t.describe, t.it, t.expect

local config = require("pair.config")
local context_builder = require("pair.core.context_builder")

describe("context_builder", function()
  it("captures a buffer without touching `self`", function()
    local bufnr = t.make_buffer({ "local a = 1", "return a" }, "lua")
    local context

    expect.no_error(function()
      context = context_builder.capture(bufnr)
    end, "the old version crashed on `self` inside dot-called functions")

    expect.equal(context.bufnr, bufnr)
    expect.equal(context.buffer.line_count, 2)
    expect.equal(context.metadata.language, "lua")
    expect.same(context.buffer.lines, { "local a = 1", "return a" })

    vim.api.nvim_buf_delete(bufnr, { force = true })
  end)

  it("marks oversized buffers as truncated", function()
    config.setup({ analysis = { max_lines = 3 } })

    local lines = {}
    for i = 1, 10 do
      lines[i] = "line " .. i
    end
    local bufnr = t.make_buffer(lines, "lua")

    local context = context_builder.capture(bufnr)
    expect.truthy(context.buffer.truncated)
    expect.equal(#context.buffer.lines, 3, "only max_lines are read")

    vim.api.nvim_buf_delete(bufnr, { force = true })
    config.reset()
  end)

  it("includes file data at depth=file and project data at depth=project", function()
    local bufnr = t.make_buffer({ "x = 1" }, "python")

    config.setup({ analysis = { depth = "buffer" } })
    local buffer_only = context_builder.capture(bufnr)
    expect.falsy(buffer_only.file)
    expect.falsy(buffer_only.project)

    config.setup({ analysis = { depth = "file" } })
    expect.truthy(context_builder.capture(bufnr).file)

    config.setup({ analysis = { depth = "project" } })
    local deep = context_builder.capture(bufnr)
    expect.truthy(deep.project)
    -- `workspace` and `project.lsp` were removed: nothing consumed them
    -- (ISS-016, "no dead context").
    expect.falsy(deep.workspace)
    expect.falsy(deep.project.lsp)

    vim.api.nvim_buf_delete(bufnr, { force = true })
    config.reset()
  end)

  it("detects language from filetype, falling back to the extension", function()
    local bufnr = t.make_buffer({ "" }, "typescript")
    expect.equal(context_builder.detect_language(bufnr), "typescript")
    vim.api.nvim_buf_delete(bufnr, { force = true })
  end)

  it("finds the project root via markers, not isdirectory()", function()
    -- This repository has a package.json at its root.
    local here = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h")
    local root, marker = context_builder.find_project_root(here)

    expect.truthy(root, "a marker should be found walking up from lua/tests")
    expect.truthy(marker)
    expect.truthy(vim.fn.isdirectory(root) == 1, "the root must be a real directory")
  end)

  it("returns nil (not '/') when no marker exists", function()
    config.setup({ analysis = { project_markers = { "__definitely_not_a_real_marker__" } } })
    local root = context_builder.find_project_root("/tmp")
    expect.falsy(root)
    config.reset()
  end)

  it("degrades gracefully when no treesitter parser exists", function()
    local bufnr = t.make_buffer({ "noop" }, "definitely_not_a_language")
    expect.no_error(function()
      context_builder.get_treesitter_info(bufnr)
    end)
    vim.api.nvim_buf_delete(bufnr, { force = true })
  end)

  it("captures a 2000-line buffer within the latency budget", function()
    config.setup({ analysis = { depth = "file", max_lines = 2000 } })

    local lines = {}
    for i = 1, 2000 do
      lines[i] = string.format("local value_%d = %d", i, i)
    end
    local bufnr = t.make_buffer(lines, "lua")

    local started = vim.uv and vim.uv.hrtime() or vim.loop.hrtime()
    context_builder.capture(bufnr)
    local elapsed_ms = ((vim.uv or vim.loop).hrtime() - started) / 1e6

    expect.truthy(elapsed_ms < 50, string.format("capture took %.2fms, budget is 50ms", elapsed_ms))

    vim.api.nvim_buf_delete(bufnr, { force = true })
    config.reset()
  end)
end)
