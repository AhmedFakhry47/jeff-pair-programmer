-- ISS-017: feedback log. Privacy is the property under test.

local t = require("tests.harness")
local describe, it, expect = t.describe, t.it, t.expect

local config = require("pair.config")
local feedback = require("pair.core.feedback")
local pair = require("pair")
local agent = require("pair.core.agent")
local ui = require("pair.ui.rendering_engine")

local TMP = vim.fn.tempname() .. "-feedback.jsonl"

local function enable()
  config.setup({
    filetypes = { "javascript" },
    feedback = { enabled = true, path = TMP },
    ui = { auto_open = true },
  })
end

local function read_log()
  local fd = io.open(TMP, "r")
  if not fd then
    return "", {}
  end
  local raw = fd:read("*a")
  fd:close()

  local records = {}
  for line in raw:gmatch("[^\n]+") do
    local ok, decoded = pcall(vim.json.decode, line)
    if ok then
      table.insert(records, decoded)
    end
  end
  return raw, records
end

describe("feedback", function()
  describe("opt-in", function()
    it("writes nothing while disabled", function()
      config.reset()
      feedback.clear()
      feedback.record({ rule = "R001", text = "x" }, "accepted", {})
      feedback.flush()
      expect.equal(feedback.count(), 0, "no file until explicitly enabled")
    end)

    it("reports its path", function()
      enable()
      expect.equal(feedback.path(), TMP)
      config.reset()
    end)
  end)

  describe("privacy", function()
    it("never writes source text to disk", function()
      enable()
      feedback.clear()

      -- A string that must not survive into the log in any form.
      local SECRET = "SUPER_SECRET_API_KEY_abcdef123456"
      local bufnr = t.make_buffer({
        string.format('const key = "%s";', SECRET),
        "console.log(key);",
      }, "javascript")

      pair.analyze(bufnr)
      agent.accept()
      agent.reject()
      pair.detach(bufnr)
      feedback.flush()

      local raw = read_log()
      expect.truthy(#raw > 0, "records should have been written")
      expect.falsy(raw:find(SECRET, 1, true), "the secret must not appear in the log")
      expect.falsy(raw:find("console.log", 1, true), "no source text at all")

      vim.api.nvim_buf_delete(bufnr, { force = true })
      feedback.clear()
      config.reset()
    end)

    it("hashes line content rather than storing it", function()
      enable()
      feedback.clear()

      feedback.record({ rule = "R001", text = "console.log(secret)", lnum = 1 }, "accepted", { lang = "javascript" })
      feedback.flush()

      local raw, records = read_log()
      expect.equal(#records, 1)
      expect.matches(records[1].line_hash, "^sha256:")
      expect.falsy(raw:find("secret", 1, true))

      feedback.clear()
      config.reset()
    end)

    it("hashes file paths", function()
      enable()
      feedback.clear()

      feedback.record({ rule = "R001", text = "x" }, "accepted", { path = "/Users/someone/private/repo/file.js" })
      feedback.flush()

      local raw, records = read_log()
      expect.truthy(records[1].file_hash)
      expect.falsy(raw:find("private", 1, true))
      expect.falsy(raw:find("someone", 1, true))

      feedback.clear()
      config.reset()
    end)

    it("produces a stable hash for identical input", function()
      expect.equal(feedback.hash("abc"), feedback.hash("abc"))
      expect.truthy(feedback.hash("abc") ~= feedback.hash("abd"))
      expect.falsy(feedback.hash(""))
      expect.falsy(feedback.hash(nil))
    end)
  end)

  describe("outcomes", function()
    it("records accepted, rejected and ignored", function()
      enable()
      feedback.clear()

      local bufnr = t.make_buffer({ "console.log(1);", "if (a == b) {}", "// TODO: x" }, "javascript")
      pair.analyze(bufnr)

      agent.accept() -- one accepted
      agent.reject() -- one rejected
      pair.detach(bufnr) -- the remainder ignored
      feedback.flush()

      local _, records = read_log()
      local outcomes = {}
      for _, r in ipairs(records) do
        outcomes[r.outcome] = (outcomes[r.outcome] or 0) + 1
      end

      expect.equal(outcomes.accepted, 1)
      expect.equal(outcomes.rejected, 1)
      expect.truthy((outcomes.ignored or 0) >= 1, "unacted suggestions are negatives")

      vim.api.nvim_buf_delete(bufnr, { force = true })
      feedback.clear()
      config.reset()
    end)

    it("captures the features a ranker needs", function()
      enable()
      feedback.clear()

      feedback.record({
        rule = "R004",
        provider = "rules",
        category = "best_practices",
        severity = "warning",
        confidence = 0.7,
        lnum = 120,
        text = "    if (a == b) {}",
        fix = { kind = "replace" },
        index = 2,
      }, "accepted", { lang = "javascript", buffer_lines = 350 })
      feedback.flush()

      local _, records = read_log()
      local r = records[1]
      expect.equal(r.rule, "R004")
      expect.equal(r.provider, "rules")
      expect.equal(r.severity, "warning")
      expect.equal(r.confidence, 0.7)
      expect.equal(r.lang, "javascript")
      expect.equal(r.indent, 4)
      expect.equal(r.line_len, 18)
      expect.equal(r.has_fix, true)
      expect.equal(r.lnum_bucket, 2, "120 / 50")
      expect.equal(r.buffer_lines_bucket, 3, "350 / 100")
      expect.equal(r.position_in_list, 2)

      feedback.clear()
      config.reset()
    end)
  end)

  describe("file handling", function()
    it("rotates when the log exceeds the cap", function()
      config.setup({ feedback = { enabled = true, path = TMP, max_bytes = 200 } })
      feedback.clear()

      for i = 1, 40 do
        feedback.record({ rule = "R00" .. (i % 5), text = string.rep("x", 20), lnum = i }, "ignored", {})
        feedback.flush()
      end

      local stat = (vim.uv or vim.loop).fs_stat(TMP)
      expect.truthy(stat, "a current log exists")
      expect.truthy((vim.uv or vim.loop).fs_stat(TMP .. ".old"), "the previous log was rotated")

      feedback.clear()
      config.reset()
    end)

    it("clear removes the log", function()
      enable()
      feedback.record({ rule = "R001", text = "x" }, "accepted", {})
      feedback.flush()
      expect.truthy(feedback.count() > 0)

      feedback.clear()
      expect.equal(feedback.count(), 0)
      config.reset()
    end)

    it("registers its commands", function()
      vim.cmd("runtime! plugin/pair.lua")
      local commands = vim.api.nvim_get_commands({})
      expect.truthy(commands["PairFeedback"])
      expect.truthy(commands["PairFeedbackClear"])
    end)
  end)
end)
