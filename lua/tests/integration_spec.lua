-- End-to-end behaviour: setup, attach, analyse, render, teardown.

local t = require("tests.harness")
local describe, it, expect = t.describe, t.it, t.expect

local pair = require("pair")
local config = require("pair.config")
local agent = require("pair.core.agent")
local ui = require("pair.ui.rendering_engine")
local state = require("pair.core.state_manager")

describe("integration", function()
  describe("setup", function()
    it("loads and starts without error", function()
      expect.no_error(function()
        pair.setup({ filetypes = { "javascript", "lua" }, delay_ms = 10 })
      end, "require('pair').setup({}) was the original load-time crash")
      expect.truthy(agent.is_running())
    end)

    it("is idempotent - no duplicate augroups", function()
      pair.setup({ delay_ms = 10 })
      pair.setup({ delay_ms = 10 })
      local autocmds = vim.api.nvim_get_autocmds({ group = "pair_agent", event = "TextChanged" })
      expect.equal(#autocmds, 1, "TextChanged registered exactly once")
    end)

    it("registers no autocmds when disabled", function()
      pair.setup({ enabled = false })
      local ok = pcall(vim.api.nvim_get_autocmds, { group = "pair_agent" })
      expect.falsy(ok, "augroup should not exist when disabled")
      expect.falsy(agent.is_running())
      pair.setup({ filetypes = { "javascript", "lua" }, delay_ms = 10 })
    end)

    it("opens no window during setup", function()
      pair.setup({ filetypes = { "javascript" }, delay_ms = 10 })
      expect.falsy(ui.is_open(), "the panel must be lazy")
    end)
  end)

  describe("keymaps", function()
    it("never remaps bare j/k globally", function()
      pair.setup({ filetypes = { "javascript" } })
      for _, key in ipairs({ "j", "k", "[", "]" }) do
        local mapping = vim.fn.maparg(key, "n")
        expect.equal(mapping, "", "normal-mode '" .. key .. "' must stay untouched")
      end
    end)

    it("maps panel keys buffer-locally only", function()
      ui.open()
      local maps = vim.api.nvim_buf_get_keymap(ui.state.buf, "n")
      local lhs = {}
      for _, m in ipairs(maps) do
        lhs[m.lhs] = true
      end
      expect.truthy(lhs["j"], "j is mapped inside the panel buffer")
      expect.truthy(lhs["q"], "q closes the panel")
      ui.close()
    end)
  end)

  describe("attach", function()
    it("attaches to a supported filetype", function()
      pair.setup({ filetypes = { "javascript" }, delay_ms = 10 })
      local bufnr = t.make_buffer({ "console.log(1);" }, "javascript")
      expect.truthy(pair.attach(bufnr))
      expect.truthy(agent.is_attached(bufnr))
      pair.detach(bufnr)
      vim.api.nvim_buf_delete(bufnr, { force = true })
    end)

    it("refuses unsupported filetypes", function()
      pair.setup({ filetypes = { "javascript" }, delay_ms = 10 })
      local bufnr = t.make_buffer({ "SELECT 1;" }, "sql")
      expect.falsy(pair.attach(bufnr))
      vim.api.nvim_buf_delete(bufnr, { force = true })
    end)

    it("is idempotent", function()
      local bufnr = t.make_buffer({ "console.log(1);" }, "javascript")
      expect.truthy(pair.attach(bufnr))
      expect.falsy(pair.attach(bufnr), "second attach is a no-op")
      pair.detach(bufnr)
      vim.api.nvim_buf_delete(bufnr, { force = true })
    end)

    it("attaches to a large buffer but the rules provider declines it", function()
      -- The size cap moved from the agent to the rules provider (ISS-016), so
      -- a large buffer still attaches and window-based providers can serve it,
      -- while the line-scanning rules opt out.
      pair.setup({ filetypes = { "javascript" }, analysis = { max_lines = 5 }, ui = { auto_open = false } })
      local lines = {}
      for i = 1, 20 do
        lines[i] = "console.log(" .. i .. ");"
      end
      local bufnr = t.make_buffer(lines, "javascript")

      expect.truthy(pair.attach(bufnr), "attach is no longer blocked by size")
      expect.equal(#pair.analyze(bufnr), 0, "but the rules provider produces nothing")

      pair.detach(bufnr)
      vim.api.nvim_buf_delete(bufnr, { force = true })
      config.reset()
    end)
  end)

  describe("analyze", function()
    it("produces suggestions and publishes diagnostics", function()
      pair.setup({ filetypes = { "javascript" }, delay_ms = 10, ui = { auto_open = false } })

      local bufnr = t.make_buffer({ "console.log(1);", "if (a == b) {}" }, "javascript")
      local suggestions = pair.analyze(bufnr)

      expect.truthy(#suggestions >= 2)

      local diagnostics = vim.diagnostic.get(bufnr, { namespace = agent.diagnostic_namespace })
      expect.equal(#diagnostics, #suggestions, "one diagnostic per suggestion")
      expect.equal(diagnostics[1].source, "pair")

      pair.detach(bufnr)
      vim.api.nvim_buf_delete(bufnr, { force = true })
    end)

    it("stores suggestions in buffer state", function()
      local bufnr = t.make_buffer({ "console.log(1);" }, "javascript")
      pair.analyze(bufnr)
      expect.truthy(#state.get_suggestions(bufnr) >= 1)
      pair.detach(bufnr)
      vim.api.nvim_buf_delete(bufnr, { force = true })
    end)

    it("returns nothing while paused", function()
      local bufnr = t.make_buffer({ "console.log(1);" }, "javascript")
      state.ignore_all(bufnr)
      expect.equal(#pair.analyze(bufnr), 0)
      state.resume()
      pair.detach(bufnr)
      vim.api.nvim_buf_delete(bufnr, { force = true })
    end)

    it("never writes into the source buffer", function()
      pair.setup({ filetypes = { "javascript" }, ui = { auto_open = true } })
      local original = { "console.log(1);", "if (a == b) {}" }
      local bufnr = t.make_buffer(vim.deepcopy(original), "javascript")

      pair.analyze(bufnr)

      expect.same(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false), original)
      expect.truthy(ui.state.buf ~= bufnr, "the panel uses its own scratch buffer")

      ui.close()
      pair.detach(bufnr)
      vim.api.nvim_buf_delete(bufnr, { force = true })
    end)
  end)

  describe("lazy-load resilience", function()
    it("attaches on typing even if the attach event was missed", function()
      -- Reproduces the plugin-manager case: the buffer exists before the agent
      -- starts, so BufEnter/FileType already fired for it.
      local bufnr = t.make_buffer({ "const a = 1;" }, "javascript")
      pair.setup({ filetypes = { "javascript" }, delay_ms = 10, ui = { auto_open = false } })
      agent.detach(bufnr)
      expect.falsy(agent.is_attached(bufnr), "precondition: not attached")

      -- The user types.
      agent.register_hooks()
      vim.api.nvim_exec_autocmds("TextChangedI", { buffer = bufnr })

      expect.truthy(agent.is_attached(bufnr), "typing must attach the buffer")

      pair.detach(bufnr)
      vim.api.nvim_buf_delete(bufnr, { force = true })
    end)

    it("picks up buffers that were already open when setup ran", function()
      local bufnr = t.make_buffer({ "console.log(1);" }, "javascript")
      vim.api.nvim_set_current_buf(bufnr)

      pair.setup({ filetypes = { "javascript" }, delay_ms = 10, ui = { auto_open = false } })
      vim.wait(500, function()
        return agent.is_attached(bufnr)
      end, 10)

      expect.truthy(agent.is_attached(bufnr), "already-open buffers must be attached")

      pair.detach(bufnr)
      vim.api.nvim_buf_delete(bufnr, { force = true })
    end)
  end)

  describe("lsp diagnostic suppression", function()
    it("hides suggestions on lines a language server already flagged", function()
      pair.setup({ filetypes = { "javascript" }, ui = { auto_open = false } })
      local bufnr = t.make_buffer({ "console.log(1);", "console.log(2);" }, "javascript")

      expect.equal(#pair.analyze(bufnr), 2, "baseline: both lines flagged")

      -- Simulate a language server reporting a problem on line 1 (0-indexed).
      local foreign_ns = vim.api.nvim_create_namespace("fake_lsp")
      vim.diagnostic.set(foreign_ns, bufnr, {
        { lnum = 0, col = 0, severity = vim.diagnostic.severity.ERROR, message = "from lsp", source = "tsserver" },
      })

      local suggestions = pair.analyze(bufnr)
      expect.equal(#suggestions, 1, "the covered line is suppressed")
      expect.equal(suggestions[1].lnum, 2, "the remaining suggestion is the uncovered line")

      vim.diagnostic.reset(foreign_ns, bufnr)
      pair.detach(bufnr)
      vim.api.nvim_buf_delete(bufnr, { force = true })
    end)

    it("keeps overlapping suggestions when suppression is disabled", function()
      pair.setup({
        filetypes = { "javascript" },
        ui = { auto_open = false },
        lsp = { suppress_overlapping = false },
      })
      local bufnr = t.make_buffer({ "console.log(1);", "console.log(2);" }, "javascript")

      local foreign_ns = vim.api.nvim_create_namespace("fake_lsp2")
      vim.diagnostic.set(foreign_ns, bufnr, {
        { lnum = 0, col = 0, severity = vim.diagnostic.severity.ERROR, message = "from lsp", source = "tsserver" },
      })

      expect.equal(#pair.analyze(bufnr), 2, "nothing suppressed when the option is off")

      vim.diagnostic.reset(foreign_ns, bufnr)
      pair.detach(bufnr)
      vim.api.nvim_buf_delete(bufnr, { force = true })
    end)
  end)

  describe("debounced analysis", function()
    it("runs after the delay when text changes", function()
      pair.setup({ filetypes = { "javascript" }, delay_ms = 20, ui = { auto_open = false } })

      local bufnr = t.make_buffer({ "const a = 1;" }, "javascript")
      pair.attach(bufnr)
      state.set_suggestions(bufnr, {})

      vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { "console.log('added');" })
      agent.schedule_analysis(bufnr)

      local fired = t.wait_for(500, function()
        return #state.get_suggestions(bufnr) > 0
      end)

      expect.truthy(fired, "debounced analysis should have produced suggestions")

      pair.detach(bufnr)
      vim.api.nvim_buf_delete(bufnr, { force = true })
    end)
  end)

  describe("accept / reject", function()
    it("records statistics and removes the suggestion", function()
      pair.setup({ filetypes = { "javascript" }, ui = { auto_open = true } })
      local bufnr = t.make_buffer({ "console.log(1);", "console.log(2);" }, "javascript")

      pair.analyze(bufnr)
      local before = #ui.state.suggestions
      expect.truthy(before >= 2)

      local accepted_before = state.get_statistics().accepted
      agent.accept()

      expect.equal(#ui.state.suggestions, before - 1)
      expect.equal(state.get_statistics().accepted, accepted_before + 1)

      local rejected_before = state.get_statistics().rejected
      agent.reject()
      expect.equal(state.get_statistics().rejected, rejected_before + 1)

      ui.close()
      pair.detach(bufnr)
      vim.api.nvim_buf_delete(bufnr, { force = true })
    end)
  end)

  describe("cleanup", function()
    it("detach clears diagnostics and buffer state", function()
      local bufnr = t.make_buffer({ "console.log(1);" }, "javascript")
      pair.attach(bufnr)
      pair.analyze(bufnr)
      pair.detach(bufnr)

      expect.equal(#vim.diagnostic.get(bufnr, { namespace = agent.diagnostic_namespace }), 0)
      expect.falsy(agent.is_attached(bufnr))
      expect.same(state.get_buffer_state(bufnr), {})

      vim.api.nvim_buf_delete(bufnr, { force = true })
    end)

    it("stop() removes hooks and disposes the panel", function()
      pair.setup({ filetypes = { "javascript" } })
      pair.stop()

      expect.falsy(agent.is_running())
      expect.falsy(ui.is_open())
      local ok = pcall(vim.api.nvim_get_autocmds, { group = "pair_agent" })
      expect.falsy(ok, "augroup is gone")
    end)
  end)

  describe("user commands", function()
    it("registers the documented commands", function()
      vim.cmd("runtime! plugin/pair.lua")
      local commands = vim.api.nvim_get_commands({})
      for _, name in ipairs({ "PairAnalyze", "PairToggle", "PairDebug", "PairSkill", "PairPause", "PairResume" }) do
        expect.truthy(commands[name], name .. " should be registered")
      end
    end)
  end)

  describe("skills", function()
    it("registers the three built-in skills", function()
      pair.setup({ filetypes = { "javascript" } })
      local skills = require("pair.skills")
      expect.same(skills.list(), { "code-gen", "code-review", "linter" })
    end)

    it("returns a structured error for an unknown skill", function()
      local result = require("pair.skills").execute("nope", {})
      expect.falsy(result.ok)
      expect.matches(result.error, "Skill not found")
    end)

    it("code-review summarises a buffer", function()
      local bufnr = t.make_buffer({ "console.log(1);" }, "javascript")
      local result = require("pair.skills").execute("code-review", { bufnr = bufnr })
      expect.truthy(result.ok)
      expect.truthy(result.summary.total >= 1)
      vim.api.nvim_buf_delete(bufnr, { force = true })
    end)

    it("code-gen emits a snippet", function()
      local result = require("pair.skills").execute("code-gen", { language = "lua", name = "demo" })
      expect.truthy(result.ok)
      expect.matches(result.code, "function demo")
    end)

    it("code-gen rejects an unsupported language", function()
      local result = require("pair.skills").execute("code-gen", { language = "cobol" })
      expect.falsy(result.ok)
      expect.matches(result.error, "no templates")
    end)
  end)

  describe("health and debug", function()
    it("checkhealth runs without error", function()
      expect.no_error(function()
        require("pair.health").check()
      end)
    end)

    it("debug_info reports the current state", function()
      pair.setup({ filetypes = { "javascript" } })
      local info = pair.debug_info()
      -- Pinned to the tag so the two cannot drift: the version was still
      -- reporting 0.1.0 three releases later, which is misleading in exactly
      -- the situation where someone is checking which build is loaded.
      expect.equal(info.version, "0.4.0")
      expect.truthy(info.running)
      expect.equal(type(info.statistics), "table")
      expect.equal(type(info.integrations), "table")

      -- Panel state: the most common question this command is asked.
      expect.equal(type(info.ui), "table")
      expect.equal(type(info.ui.suggestions_window_open), "boolean")
      expect.equal(type(info.ui.quality_window_open), "boolean")
      expect.equal(info.ui.layout, require("pair.config").get().ui.layout)
    end)
  end)
end)
