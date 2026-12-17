-- ISS-034: suggestions must keep up with typing.
local t = require("tests.harness")
local describe, it, expect = t.describe, t.it, t.expect

local config = require("pair.config")
local cache = require("pair.core.completion_cache")

describe("completion cache", function()
  it("serves the remainder when the user types what was proposed", function()
    cache.clear()
    cache.store(1, "def totals(rows):\n    ", "", "return sum(rows)", "single")

    -- Typed "return " - exactly the start of the proposal.
    local remainder = cache.reuse(1, "def totals(rows):\n    return ", "", "single")
    expect.equal(remainder, "sum(rows)", "only what is left to write")
  end)

  it("returns the whole completion when nothing has been typed", function()
    cache.clear()
    cache.store(1, "prefix", "", "value", "single")
    expect.equal(cache.reuse(1, "prefix", "", "single"), "value")
  end)

  it("gives up as soon as the text diverges", function()
    cache.clear()
    cache.store(1, "prefix", "", "return sum(rows)", "single")

    -- The user typed something else entirely.
    expect.falsy(cache.reuse(1, "prefixtotal", "", "single"), "a different question")
  end)

  it("drops the entry once it has been fully typed", function()
    cache.clear()
    cache.store(1, "prefix", "", "abc", "single")
    expect.falsy(cache.reuse(1, "prefixabc", "", "single"), "nothing left to suggest")
    expect.falsy(cache.reuse(1, "prefix", "", "single"), "and the entry is gone")
  end)

  it("will not reuse across a changed suffix", function()
    cache.clear()
    cache.store(1, "prefix", "    return None", "value", "single")
    expect.falsy(cache.reuse(1, "prefix", "    raise", "single"), "the text after the cursor changed")
  end)

  it("will not reuse a deletion", function()
    cache.clear()
    cache.store(1, "prefix_long", "", "value", "single")
    expect.falsy(cache.reuse(1, "prefix", "", "single"), "shorter prefix is not an extension")
  end)

  it("will not serve a single line to a request for a block", function()
    cache.clear()
    cache.store(1, "prefix", "", "one line", "single")
    expect.falsy(cache.reuse(1, "prefix", "", "multi"), "a block was asked for")
  end)

  it("is scoped to the buffer it was made for", function()
    cache.clear()
    cache.store(1, "prefix", "", "value", "single")
    expect.falsy(cache.reuse(2, "prefix", "", "single"), "another buffer, another context")

    cache.forget(1)
    expect.falsy(cache.reuse(1, "prefix", "", "single"), "forgotten with its buffer")
  end)
end)

describe("typing budget", function()
  local llm = require("pair.providers.local_llm")
  local generator = require("pair.core.recommendation_generator")
  local providers = require("pair.providers")

  local function ctx(lines, cursor_lnum, cursor_col)
    local padded = { "import csv", "import json" }
    for _, line in ipairs(lines) do
      table.insert(padded, line)
    end
    return {
      bufnr = 1,
      window = {
        start_lnum = 1,
        end_lnum = #padded,
        cursor_lnum = (cursor_lnum or #lines) + 2,
        cursor_col = cursor_col or 4,
        lines = padded,
      },
      buffer = { lines = padded, line_count = #padded },
      metadata = { language = "python" },
      file = { filetype = "python" },
    }
  end

  local function stub(response)
    local record = { calls = 0, bodies = {} }
    llm.request = function(_, body, _, callback)
      record.calls = record.calls + 1
      table.insert(record.bodies, body)
      callback(nil, { response = response })
      return { kill = function() end }
    end
    return record
  end

  it("asks for a single line while typing, even with multiline on", function()
    config.setup({
      filetypes = { "python" },
      providers = { "local_llm" },
      local_llm = { enabled = true, multiline = true, max_tokens = 24, multiline_max_tokens = 96 },
      suggestions = { minimum_confidence = 0 },
    })
    providers.initialize()
    local record = stub("totals = {}")

    -- Pretend we are mid-insert, through the seam the provider consults.
    local real_is_typing = llm.is_typing
    llm.is_typing = function()
      return true
    end

    generator.generate(ctx({ "def totals(rows):", "    " }, 2), function() end)

    llm.is_typing = real_is_typing

    expect.equal(record.bodies[1].options.num_predict, 24, "one line's worth of tokens, not a block's")
    local joined = table.concat(record.bodies[1].options.stop, "|")
    expect.matches(joined, "\n", "the newline stop is back while typing")

    llm.request = nil
    config.reset()
  end)

  it("asks for the block once typing stops", function()
    config.setup({
      filetypes = { "python" },
      providers = { "local_llm" },
      local_llm = { enabled = true, multiline = true, max_tokens = 24, multiline_max_tokens = 96 },
      suggestions = { minimum_confidence = 0 },
    })
    providers.initialize()
    local record = stub("totals = {}")

    -- Normal mode: the user has paused or left insert.
    generator.generate(ctx({ "def totals(rows):", "    " }, 2), function() end)

    expect.equal(record.bodies[1].options.num_predict, 96, "the full block budget")

    llm.request = nil
    config.reset()
  end)

  it("does not restate the partial word under the cursor", function()
    -- Typed "    r"; the model answers "rows = load_rows(path)". Inserted as
    -- is that gives "    rrows = ...".
    config.setup({
      filetypes = { "python" },
      providers = { "local_llm" },
      local_llm = { enabled = true, multiline = false },
      suggestions = { minimum_confidence = 0 },
    })
    providers.initialize()
    stub("rows = load_rows(path)")

    local captured
    generator.generate(ctx({ "def totals(path):", "    r" }, 2, 5), function(_, suggestions)
      captured = suggestions[1]
    end)

    expect.equal(captured.fix.replacement[1], "ows = load_rows(path)", "the typed 'r' is not repeated")

    llm.request = nil
    config.reset()
  end)

  it("leaves the completion alone when there is no overlap", function()
    config.setup({
      filetypes = { "python" },
      providers = { "local_llm" },
      local_llm = { enabled = true, multiline = false },
      suggestions = { minimum_confidence = 0 },
    })
    providers.initialize()
    stub("return sum(rows)")

    local captured
    -- Cursor after an indent only: no partial identifier to overlap with.
    generator.generate(ctx({ "def totals(path):", "    " }, 2, 4), function(_, suggestions)
      captured = suggestions[1]
    end)

    expect.equal(captured.fix.replacement[1], "return sum(rows)", "untouched")

    llm.request = nil
    config.reset()
  end)

  it("does not trim when the word merely resembles the completion", function()
    config.setup({
      filetypes = { "python" },
      providers = { "local_llm" },
      local_llm = { enabled = true, multiline = false },
      suggestions = { minimum_confidence = 0 },
    })
    providers.initialize()
    stub("total_revenue = 0")

    local captured
    -- Typed "ret": the completion does not start with it, so nothing is cut.
    generator.generate(ctx({ "def totals(path):", "    ret" }, 2, 7), function(_, suggestions)
      captured = suggestions[1]
    end)

    expect.equal(captured.fix.replacement[1], "total_revenue = 0", "no overlap, no trim")

    llm.request = nil
    config.reset()
  end)

  it("makes no request at all when typing along with the proposal", function()
    config.setup({
      filetypes = { "python" },
      providers = { "local_llm" },
      local_llm = { enabled = true, multiline = false },
      suggestions = { minimum_confidence = 0 },
    })
    providers.initialize()
    local record = stub("return sum(rows)")

    generator.generate(ctx({ "def totals(rows):", "    " }, 2), function() end)
    expect.equal(record.calls, 1, "the first one has to be asked")

    -- Now the user types "return ", which is what the model proposed. The
    -- cursor moves with it: leaving it at column 4 would put the typed text in
    -- the SUFFIX, which is a different question entirely.
    generator.generate(ctx({ "def totals(rows):", "    return " }, 2, 11), function(_, suggestions)
      expect.equal(suggestions[1].text, "sum(rows)", "served the remainder")
    end)

    expect.equal(record.calls, 1, "no second request: it was already answered")

    llm.request = nil
    config.reset()
  end)
end)
