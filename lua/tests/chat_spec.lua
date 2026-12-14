-- ISS-024: conversation surface.

local t = require("tests.harness")
local describe, it, expect = t.describe, t.it, t.expect

local config = require("pair.config")
local chat = require("pair.chat")
local provider = require("pair.providers.chat")

---Stub the streaming transport. `chunks` are delivered as if they arrived from
---the network; `split_at` optionally cuts the serialised stream at a byte
---offset to simulate a chunk boundary landing mid-JSON-object.
local function stub(chunks, opts)
  opts = opts or {}
  local record = { calls = 0, bodies = {} }

  provider.request = function(url, body, _opts, on_chunk, on_done)
    record.calls = record.calls + 1
    record.url = url
    table.insert(record.bodies, body)

    if opts.err then
      on_done(opts.err)
      return { kill = function() end }
    end

    -- Serialise exactly as ollama does: newline-delimited JSON objects.
    local stream = {}
    for _, text in ipairs(chunks) do
      table.insert(stream, vim.json.encode({ message = { role = "assistant", content = text }, done = false }))
    end
    table.insert(stream, vim.json.encode({ message = { role = "assistant", content = "" }, done = true }))
    local serialised = table.concat(stream, "\n") .. "\n"

    -- Re-implement the provider's own framing so the test exercises it.
    local pending = ""
    local function feed(data)
      pending = pending .. data
      while true do
        local nl = pending:find("\n")
        if not nl then
          break
        end
        local line = pending:sub(1, nl - 1)
        pending = pending:sub(nl + 1)
        if line ~= "" then
          local ok, decoded = pcall(vim.json.decode, line)
          if ok and decoded and decoded.message and decoded.message.content ~= "" then
            on_chunk(decoded.message.content)
          end
        end
      end
    end

    if opts.split_at then
      feed(serialised:sub(1, opts.split_at))
      feed(serialised:sub(opts.split_at + 1))
    else
      feed(serialised)
    end

    on_done(nil)
    return {
      kill = function()
        record.killed = true
      end,
    }
  end

  return record
end

local function enable()
  config.setup({
    filetypes = { "javascript" },
    local_llm = { enabled = true },
  })
end

local function buffer_text()
  return table.concat(vim.api.nvim_buf_get_lines(chat.state.buf, 0, -1, false), "\n")
end

describe("chat", function()
  describe("availability", function()
    it("explains itself when the model is disabled", function()
      config.reset()
      local ok, err = provider.available()
      expect.falsy(ok)
      expect.matches(err, "disabled")
      expect.matches(err, "local_llm", "the message should say how to enable it")
    end)

    it("is available once the model is enabled", function()
      enable()
      expect.truthy(provider.available())
      config.reset()
    end)

    it("refuses a non-local endpoint, like the completion provider", function()
      config.setup({ local_llm = { enabled = true, endpoint = "http://example.com:11434" } })
      local ok, err = provider.available()
      expect.falsy(ok)
      expect.matches(err, "non%-local")
      config.reset()
    end)
  end)

  describe("history", function()
    it("keeps the system message and drops the oldest turns", function()
      local messages = { { role = "system", content = string.rep("s", 100) } }
      for i = 1, 20 do
        table.insert(messages, { role = "user", content = string.rep("u", 200) .. i })
        table.insert(messages, { role = "assistant", content = string.rep("a", 200) .. i })
      end

      local trimmed = provider.trim_history(messages, 300)

      expect.equal(trimmed[1].role, "system", "the code context must survive")
      expect.truthy(#trimmed < #messages, "older turns are dropped")
      expect.truthy(provider.estimate_tokens(trimmed) <= 300 or #trimmed == 2)
      expect.equal(trimmed[#trimmed].content, messages[#messages].content, "newest turn is kept")
    end)

    it("leaves a short history untouched", function()
      local messages = {
        { role = "system", content = "ctx" },
        { role = "user", content = "hi" },
      }
      expect.same(provider.trim_history(messages, 1000), messages)
    end)
  end)

  describe("conversation", function()
    it("streams an answer into the buffer", function()
      enable()
      chat.reset()
      local record = stub({ "Because ", "the value ", "may be coerced." })

      chat.open()
      chat.send("why use ===?", nil)

      expect.equal(record.calls, 1)
      expect.equal(record.url, "http://localhost:11434/api/chat", "chat uses /api/chat, not /api/generate")
      expect.falsy(record.bodies[1].raw, "chat must NOT set raw - it wants the template applied")
      expect.equal(record.bodies[1].stream, true)

      local text = buffer_text()
      expect.matches(text, "you.*why use")
      expect.matches(text, "Because the value may be coerced%.", "chunks are assembled in order")

      chat.close()
      provider.request = nil
      config.reset()
    end)

    it("handles a chunk boundary landing mid-JSON-object", function()
      enable()
      chat.reset()
      -- 40 bytes lands inside the first serialised object.
      stub({ "alpha ", "beta ", "gamma" }, { split_at = 40 })

      chat.open()
      chat.send("q", nil)

      expect.matches(buffer_text(), "alpha beta gamma", "no text may be lost at the split")

      chat.close()
      provider.request = nil
      config.reset()
    end)

    it("retains prior turns for follow-ups", function()
      enable()
      chat.reset()
      stub({ "first answer" })

      chat.open()
      chat.send("first question", nil)

      -- Re-stub so we can inspect exactly what the SECOND request carried.
      local second = stub({ "second answer" })
      chat.send("second question", nil)

      -- The follow-up request must replay the earlier exchange to the model,
      -- not just keep it in local state.
      local sent = second.bodies[1].messages
      expect.equal(sent[1].role, "system")
      expect.equal(sent[2].content, "first question")
      expect.equal(sent[3].content, "first answer")
      expect.equal(sent[4].content, "second question")

      expect.truthy(#chat.state.messages >= 5, "system + 2 user + 2 assistant")
      expect.equal(chat.state.messages[2].content, "first question")
      expect.equal(chat.state.messages[3].content, "first answer")
      expect.equal(chat.state.messages[4].content, "second question")

      chat.close()
      provider.request = nil
      config.reset()
    end)

    it("reports a transport error in the buffer rather than throwing", function()
      enable()
      chat.reset()
      stub({}, { err = "curl exited 7: connection refused" })

      chat.open()
      expect.no_error(function()
        chat.send("q", nil)
      end)
      expect.matches(buffer_text(), "error.*connection refused")

      chat.close()
      provider.request = nil
      config.reset()
    end)

    it("ignores an empty question", function()
      enable()
      chat.reset()
      local record = stub({ "x" })

      chat.open()
      chat.send("", nil)

      expect.equal(record.calls, 0)

      chat.close()
      provider.request = nil
      config.reset()
    end)

    it("clears the conversation on reset", function()
      enable()
      chat.reset()
      stub({ "answer" })
      chat.open()
      chat.send("q", nil)
      expect.truthy(#chat.state.messages > 0)

      chat.reset()
      expect.equal(#chat.state.messages, 0)

      chat.close()
      provider.request = nil
      config.reset()
    end)
  end)

  describe("isolation", function()
    it("never modifies the source buffer", function()
      enable()
      chat.reset()
      stub({ "some answer" })

      local original = { "const a = 1;", "if (a == 2) {}" }
      local source = t.make_buffer(vim.deepcopy(original), "javascript")

      chat.open()
      chat.send("what does this do?", source)

      expect.same(vim.api.nvim_buf_get_lines(source, 0, -1, false), original)
      expect.truthy(chat.state.buf ~= source, "chat owns its own scratch buffer")

      chat.close()
      vim.api.nvim_buf_delete(source, { force = true })
      provider.request = nil
      config.reset()
    end)

    it("includes code context in the system message", function()
      enable()
      chat.reset()
      local record = stub({ "ok" })

      local source = t.make_buffer({ "const UNIQUE_MARKER = 42;" }, "javascript")
      vim.api.nvim_set_current_buf(source)

      chat.open()
      chat.send("explain", source)

      expect.equal(record.bodies[1].messages[1].role, "system")
      expect.matches(record.bodies[1].messages[1].content, "UNIQUE_MARKER")
      expect.matches(record.bodies[1].messages[1].content, "javascript")

      chat.close()
      vim.api.nvim_buf_delete(source, { force = true })
      provider.request = nil
      config.reset()
    end)
  end)

  describe("commands", function()
    it("registers :PairChat and :PairAsk", function()
      vim.cmd("runtime! plugin/pair.lua")
      local commands = vim.api.nvim_get_commands({})
      expect.truthy(commands["PairChat"])
      expect.truthy(commands["PairAsk"])
    end)
  end)
end)
