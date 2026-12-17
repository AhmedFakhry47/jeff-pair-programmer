-- ISS-015 (local model provider) + ISS-021 (privacy guarantees).

local t = require("tests.harness")
local describe, it, expect = t.describe, t.it, t.expect

local config = require("pair.config")
local providers = require("pair.providers")
local llm = require("pair.providers.local_llm")
local generator = require("pair.core.recommendation_generator")

---Install a stub transport. Returns a table recording what was sent, so the
---suite needs neither an HTTP server nor a model.
local function stub(response, opts)
  opts = opts or {}
  local record = { calls = 0, bodies = {}, urls = {} }
  llm.request = function(url, body, req_opts, callback)
    record.calls = record.calls + 1
    table.insert(record.urls, url)
    table.insert(record.bodies, body)
    record.last_timeout = req_opts.timeout_ms

    if opts.delay_ms then
      vim.fn.timer_start(opts.delay_ms, function()
        callback(opts.err, response)
      end)
    else
      callback(opts.err, response)
    end
    return {
      kill = function()
        record.killed = true
      end,
    }
  end
  return record
end

---Build a context. Lines are padded with a realistic preamble so the fixture
---clears `min_context_chars` - these tests exercise request shape, and the
---sparse-context guard has its own tests below.
local function ctx(lines, cursor_lnum, cursor_col)
  local padded = { "const fs = require('fs');", "const path = require('path');" }
  local offset = #padded
  for _, line in ipairs(lines) do
    table.insert(padded, line)
  end
  return {
    bufnr = 1,
    window = {
      start_lnum = 1,
      end_lnum = #padded,
      cursor_lnum = (cursor_lnum or #lines) + offset,
      cursor_col = cursor_col or 0,
      lines = padded,
    },
    buffer = { lines = padded, line_count = #padded },
    metadata = { language = "javascript" },
  }
end

---A deliberately sparse context, below the guard threshold.
local function sparse_ctx(lines)
  return {
    bufnr = 1,
    window = { start_lnum = 1, end_lnum = #lines, cursor_lnum = #lines, cursor_col = 0, lines = lines },
    buffer = { lines = lines, line_count = #lines },
    metadata = { language = "python" },
  }
end

local function enable(extra)
  config.setup(vim.tbl_deep_extend("force", {
    filetypes = { "javascript" },
    providers = { "local_llm" },
    local_llm = { enabled = true },
    suggestions = { max_count = 10, minimum_confidence = 0.0 },
  }, extra or {}))
  providers.initialize()
end

describe("local_llm provider", function()
  describe("opt-in", function()
    it("is disabled by default", function()
      config.reset()
      expect.falsy(config.get().local_llm.enabled)
      expect.falsy(llm.supports(ctx({ "a" })), "must not participate until enabled")
    end)

    it("performs no request when disabled", function()
      config.reset()
      local record = stub({ response = "x" })
      generator.generate(ctx({ "const a = 1;" }))
      expect.equal(record.calls, 0, "default config must make zero network calls")
      llm.request = nil
    end)
  end)

  describe("request shape", function()
    it("sets raw = true so ollama does not apply a chat template", function()
      enable()
      local record = stub({ response = "const b = 2;" })

      generator.generate(ctx({ "const a = 1;", "" }, 2))

      expect.equal(record.calls, 1)
      expect.equal(record.bodies[1].raw, true, "without raw=true the model returns prose, not code")
      expect.equal(record.bodies[1].stream, false)
      llm.request = nil
      config.reset()
    end)

    it("sends a fill-in-middle prompt", function()
      enable()
      local record = stub({ response = "x" })

      generator.generate(ctx({ "function f() {", "", "}" }, 2))

      local sent = record.bodies[1].prompt
      expect.matches(sent, "<|fim_prefix|>")
      expect.matches(sent, "<|fim_suffix|>")
      expect.matches(sent, "<|fim_middle|>$")
      llm.request = nil
      config.reset()
    end)

    it("targets the configured endpoint and model", function()
      enable({ local_llm = { model = "starcoder2:3b" } })
      local record = stub({ response = "x" })

      generator.generate(ctx({ "a", "" }, 2))

      expect.equal(record.urls[1], "http://localhost:11434/api/generate")
      expect.equal(record.bodies[1].model, "starcoder2:3b")
      expect.equal(record.bodies[1].keep_alive, "10m", "keep the model resident")
      llm.request = nil
      config.reset()
    end)

    it("passes the configured timeout to the transport", function()
      enable({ local_llm = { timeout_ms = 250 } })
      local record = stub({ response = "x" })
      generator.generate(ctx({ "a", "" }, 2))
      expect.equal(record.last_timeout, 250)
      llm.request = nil
      config.reset()
    end)
  end)

  describe("responses", function()
    it("maps a single-line completion to an applyable fix", function()
      enable()
      stub({ response = "const config = JSON.parse(raw);" })

      local out
      generator.generate(ctx({ "function f() {", "  " }, 2, 2), function(_, s)
        out = s
      end)

      expect.equal(#out, 1)
      expect.equal(out[1].provider, "local_llm")
      expect.equal(out[1].rule, "LLM")
      expect.truthy(out[1].fix, "single-line completions are applyable")
      expect.equal(out[1].fix.kind, "insert")
      expect.same(out[1].fix.replacement, { "const config = JSON.parse(raw);" })
      llm.request = nil
      config.reset()
    end)

    it("applies the first line of a multi-line completion", function()
      enable()
      stub({ response = "if (x) {\n  doThing();\n}" })

      local out
      generator.generate(ctx({ "a", "" }, 2), function(_, s)
        out = s
      end)

      expect.equal(#out, 1)
      -- FIM models usually continue past the insertion point; refusing to apply
      -- anything multi-line would make accept useless for nearly every model
      -- suggestion.
      expect.truthy(out[1].fix, "the inline first line is applyable")
      expect.same(out[1].fix.replacement, { "if (x) {" })
      expect.same(out[1].continuation, { "  doThing();", "}" })
      expect.matches(out[1].reason, "3 lines")
      llm.request = nil
      config.reset()
    end)

    it("is not applyable when the first line is blank", function()
      enable()
      stub({ response = "\n  doThing();" })

      local out
      generator.generate(ctx({ "a", "" }, 2), function(_, s)
        out = s
      end)

      expect.falsy(out[1].fix, "inserting an empty string is not a fix")
      llm.request = nil
      config.reset()
    end)

    it("produces nothing for an empty completion", function()
      enable()
      stub({ response = "   \n  " })

      local out
      generator.generate(ctx({ "a", "" }, 2), function(_, s)
        out = s
      end)

      expect.equal(#out, 0)
      llm.request = nil
      config.reset()
    end)

    it("survives a transport error without losing other providers", function()
      config.setup({
        filetypes = { "javascript" },
        providers = { "rules", "local_llm" },
        local_llm = { enabled = true },
        suggestions = { max_count = 10, minimum_confidence = 0.0 },
      })
      providers.initialize()
      stub(nil, { err = "curl exited 7: connection refused" })

      local out
      generator.generate(ctx({ "console.log(1);", "" }, 2), function(_, s)
        out = s
      end)

      expect.truthy(#out >= 1, "the rules provider's findings must survive")
      expect.equal(out[1].provider, "rules")
      llm.request = nil
      config.reset()
    end)

    it("survives malformed JSON", function()
      enable()
      stub(nil, { err = "malformed JSON from model endpoint" })

      expect.no_error(function()
        generator.generate(ctx({ "a", "" }, 2), function() end)
      end)
      llm.request = nil
      config.reset()
    end)
  end)

  describe("privacy (ISS-021)", function()
    it("refuses a non-local endpoint by default", function()
      enable({ local_llm = { endpoint = "http://evil.example.com:11434" } })
      local record = stub({ response = "x" })

      local reported
      generator.generate(ctx({ "secret_token = 'abc'", "" }, 2), function(_, _, errors)
        reported = (errors or {})[1]
      end)

      expect.equal(record.calls, 0, "no request may be made to a remote host")
      expect.truthy(reported, "the refusal must be surfaced, not silent")
      expect.equal(reported.provider, "local_llm")
      expect.matches(reported.err, "non%-local host", "the refusal must say why")
      expect.matches(reported.err, "allow_remote", "and how to override it deliberately")
      llm.request = nil
      config.reset()
    end)

    it("allows a remote endpoint only with an explicit override", function()
      enable({ local_llm = { endpoint = "http://10.0.0.5:11434", allow_remote = true } })
      local record = stub({ response = "x" })

      generator.generate(ctx({ "a", "" }, 2), function() end)

      expect.equal(record.calls, 1, "explicit opt-in is honoured")
      llm.request = nil
      config.reset()
    end)

    it("treats 127.0.0.1 and ::1 as local", function()
      for _, host in ipairs({ "http://127.0.0.1:11434", "http://localhost:1234" }) do
        enable({ local_llm = { endpoint = host } })
        local record = stub({ response = "x" })
        generator.generate(ctx({ "a", "" }, 2), function() end)
        expect.equal(record.calls, 1, host .. " should be allowed")
        llm.request = nil
      end
      config.reset()
    end)

    it("prewarm does nothing while the provider is disabled", function()
      config.reset()
      llm._warmed = false
      local record = stub({ response = "" })
      llm.prewarm()
      expect.equal(record.calls, 0)
      llm.request = nil
    end)
  end)

  describe("sparse context", function()
    it("asks nothing when there is almost no code", function()
      enable()
      local record = stub({ response = "import React from 'react';" })

      -- A brand-new, essentially empty file. Observed before this guard: the
      -- model confidently suggested JavaScript inside a .py file.
      generator.generate(sparse_ctx({ "" }), function() end)
      generator.generate(sparse_ctx({ "x = 1" }), function() end)

      expect.equal(record.calls, 0, "no request may be made without real context")

      llm.request = nil
      config.reset()
    end)

    it("asks once there is enough context", function()
      enable({ local_llm = { min_context_chars = 10 } })
      local record = stub({ response = "ok" })

      generator.generate(sparse_ctx({ "def load(path):", "    return json." }), function() end)

      expect.equal(record.calls, 1)
      llm.request = nil
      config.reset()
    end)

    it("anchors the prompt to the buffer language", function()
      enable({ local_llm = { min_context_chars = 10 } })
      local record = stub({ response = "ok" })

      generator.generate(sparse_ctx({ "def load(path):", "    return json." }), function() end)

      expect.matches(record.bodies[1].prompt, "# python", "a language hint keeps it in the right language")
      llm.request = nil
      config.reset()
    end)
  end)

  describe("cold start", function()
    it("uses a generous deadline until the model has answered once", function()
      enable({ local_llm = { timeout_ms = 1000, cold_timeout_ms = 20000 } })
      llm._ready = false

      expect.equal(llm.current_timeout(), 20000, "cold: wait for the model to load")

      local record = stub({ response = "x" })
      generator.generate(ctx({ "a", "" }, 2), function() end)
      expect.equal(record.last_timeout, 20000, "the cold deadline is what gets sent")

      -- Having answered, the model is resident; tighten up.
      expect.truthy(llm._ready)
      expect.equal(llm.current_timeout(), 1000)

      -- A different context, as typing another character would produce. An
      -- identical one is served from the completion cache and never reaches
      -- the transport, which is correct but tests nothing about timeouts.
      local second = stub({ response = "y" })
      generator.generate(ctx({ "a", "b" }, 2), function() end)
      expect.equal(second.last_timeout, 1000, "warm requests must not wait 20s")

      llm.request = nil
      config.reset()
    end)

    it("does not mark the model ready when the request fails", function()
      enable()
      llm._ready = false
      stub(nil, { err = "curl exited 7: connection refused" })

      generator.generate(ctx({ "a", "" }, 2), function() end)

      expect.falsy(llm._ready, "a failure is not evidence the model is loaded")
      llm.request = nil
      config.reset()
    end)
  end)

  describe("block-end stop tokens", function()
    ---Context with a chosen language, since the shared helper is javascript.
    local function ctx_lang(language)
      local c = ctx({ "function f() {", "  " }, 2, 2)
      c.metadata.language = language
      c.file = { filetype = language }
      return c
    end

    it("tells the model where to stop in multi-line mode", function()
      enable({ local_llm = { multiline = true } })
      local record = stub("x = 1")

      generator.generate(ctx_lang("python"), function() end)

      local joined = table.concat(record.bodies[1].options.stop, "|")
      expect.matches(joined, "def ", "a new def means the block ended")
      expect.matches(joined, "__name__", "module-level code is not part of the function")
      expect.falsy(joined:match("^\n|") or joined:match("|\n|"), "the bare newline stop is still dropped")

      llm.request = nil
      config.reset()
    end)

    it("uses the language's own block markers", function()
      enable({ local_llm = { multiline = true } })
      local record = stub("x = 1")

      generator.generate(ctx_lang("javascript"), function() end)

      local joined = table.concat(record.bodies[1].options.stop, "|")
      expect.matches(joined, "function ", "javascript markers")
      expect.falsy(joined:match("__name__"), "python markers do not leak into javascript")

      llm.request = nil
      config.reset()
    end)

    it("falls back to a generic marker for unknown languages", function()
      enable({ local_llm = { multiline = true } })
      local record = stub("x = 1")

      generator.generate(ctx_lang("haskell"), function() end)

      local joined = table.concat(record.bodies[1].options.stop, "|")
      expect.matches(joined, "\n\n\n", "a blank gap still ends a block")

      llm.request = nil
      config.reset()
    end)

    it("adds none of them in single-line mode", function()
      enable({ local_llm = { multiline = false } })
      local record = stub("x = 1")

      generator.generate(ctx_lang("python"), function() end)

      local joined = table.concat(record.bodies[1].options.stop, "|")
      expect.falsy(joined:match("__name__"), "the newline stop already ends it")

      llm.request = nil
      config.reset()
    end)
  end)

  describe("error classification", function()
    it("reports a timeout as a timeout and forgets readiness", function()
      enable()
      llm._ready = true
      llm._unavailable_reported = false
      stub(nil, { err = "curl exited 28: Operation timed out after 6001 milliseconds" })

      local reported
      generator.generate(ctx({ "const a = 1;", "" }, 2), function(_, _, errors)
        reported = (errors or {})[1]
      end)

      expect.equal(reported.err, "timeout", "classified, not raw curl text")
      expect.falsy(llm._ready, "an idle daemon may have evicted the model; next request pays the cold load")

      llm.request = nil
      config.reset()
    end)

    it("reports a refused connection as unreachable", function()
      enable()
      llm._unavailable_reported = false
      stub(nil, { err = "curl exited 7: Failed to connect to localhost port 11434: Connection refused" })

      local reported
      generator.generate(ctx({ "const a = 1;", "" }, 2), function(_, _, errors)
        reported = (errors or {})[1]
      end)

      expect.equal(reported.err, "unreachable")

      llm.request = nil
      config.reset()
    end)

    it("passes an unrecognised failure through as an error", function()
      enable()
      llm._unavailable_reported = false
      stub(nil, { err = "curl exited 52: Empty reply from server" })

      local reported
      generator.generate(ctx({ "const a = 1;", "" }, 2), function(_, _, errors)
        reported = (errors or {})[1]
      end)

      expect.equal(reported.err, "error")

      llm.request = nil
      config.reset()
    end)
  end)

  describe("cancellation", function()
    it("kills an in-flight request", function()
      enable()
      local record = stub({ response = "x" }, { delay_ms = 100 })

      generator.generate(ctx({ "a", "" }, 2), function() end)
      llm.cancel()

      expect.truthy(record.killed, "cancel must terminate the subprocess")
      llm.request = nil
      config.reset()
    end)
  end)
end)
