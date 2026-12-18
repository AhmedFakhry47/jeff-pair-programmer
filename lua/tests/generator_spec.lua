local t = require("tests.harness")
local describe, it, expect = t.describe, t.it, t.expect

local config = require("pair.config")
local generator = require("pair.core.recommendation_generator")
local context_builder = require("pair.core.context_builder")

describe("recommendation_generator", function()
  it("filters by confidence", function()
    local out = generator.filter_by_confidence({
      { confidence = 0.9 },
      { confidence = 0.2 },
      {},
    }, 0.5)
    expect.equal(#out, 1)
  end)

  it("ranks by priority, then confidence, then line", function()
    local priority = { security = 1, style = 5 }
    local ranked = generator.rank({
      { category = "style", confidence = 0.9, lnum = 1 },
      { category = "security", confidence = 0.5, lnum = 9 },
      { category = "security", confidence = 0.8, lnum = 3 },
    }, priority)

    expect.equal(ranked[1].category, "security")
    expect.equal(ranked[1].confidence, 0.8, "higher confidence wins within a category")
    expect.equal(ranked[3].category, "style")
  end)

  it("deduplicates the same rule on the same line", function()
    local out = generator.deduplicate({
      { rule = "R001", lnum = 2, title = "a" },
      { rule = "R001", lnum = 2, title = "a" },
      { rule = "R001", lnum = 3, title = "a" },
    })
    expect.equal(#out, 2)
  end)

  it("truncates to max_count", function()
    local out = generator.truncate({ 1, 2, 3, 4, 5 }, 2)
    expect.equal(#out, 2)
  end)

  it("never drops the completion to make room for findings", function()
    -- Six rule findings and one completion with max_count = 6 removed the
    -- completion entirely: the only entry with an action attached, cut
    -- because it ranked seventh. Reported as "the suggestions pane is empty".
    local items = {}
    for i = 1, 6 do
      table.insert(items, { rule = "R0" .. i, category = "performance", confidence = 0.9, title = "finding " .. i })
    end
    table.insert(items, { rule = "LLM", category = "completion", confidence = 0.6, title = "Complete 4 lines" })

    local out = generator.truncate(items, 6)

    expect.equal(#out, 6, "still within the budget")
    local has_completion = false
    for _, s in ipairs(out) do
      if s.category == "completion" then
        has_completion = true
      end
    end
    expect.truthy(has_completion, "the completion survives; a finding is dropped instead")
  end)

  it("leaves a list without completions alone", function()
    local items = {}
    for i = 1, 5 do
      table.insert(items, { rule = "R0" .. i, category = "style", confidence = 0.5 })
    end
    expect.equal(#generator.truncate(items, 3), 3)
  end)

  it("formats with every field the UI expects", function()
    local out = generator.format({ { rule = "R001", lnum = 4 } })
    local s = out[1]
    expect.equal(s.index, 1)
    expect.equal(s.title, "Suggestion", "missing titles get a default")
    expect.equal(s.severity, "info")
    expect.equal(s.confidence, 0)
    expect.equal(s.lnum, 4)
  end)

  it("returns an empty list for a nil or malformed context", function()
    expect.same(generator.generate(nil), {})
    expect.same(generator.generate({}), {})
  end)

  it("runs end to end over a real buffer", function()
    config.setup({ filetypes = { "javascript" }, suggestions = { max_count = 10 } })

    local bufnr = t.make_buffer({
      "function handler(input) {",
      "  console.log(input);",
      "  if (input == null) { return; }",
      "  // TODO: validate",
      "  eval(input);",
      "}",
    }, "javascript")

    local context = context_builder.capture(bufnr)
    local suggestions = generator.generate(context)

    expect.truthy(#suggestions >= 4, "expected debug/loose-equality/todo/eval findings")

    local by_rule = {}
    for _, s in ipairs(suggestions) do
      by_rule[s.rule] = true
    end
    expect.truthy(by_rule["R001"], "R001 console.log")
    expect.truthy(by_rule["R002"], "R002 unowned TODO")
    expect.truthy(by_rule["R004"], "R004 loose equality")
    expect.truthy(by_rule["R005"], "R005 eval")

    expect.equal(suggestions[1].category, "security", "security outranks everything else")

    vim.api.nvim_buf_delete(bufnr, { force = true })
    config.reset()
  end)

  it("honours disabled_rules", function()
    config.setup({ filetypes = { "javascript" }, suggestions = { disabled_rules = { "R001" } } })

    local bufnr = t.make_buffer({ "console.log(1);" }, "javascript")
    local suggestions = generator.generate(context_builder.capture(bufnr))

    for _, s in ipairs(suggestions) do
      expect.truthy(s.rule ~= "R001", "R001 should be disabled")
    end

    vim.api.nvim_buf_delete(bufnr, { force = true })
    config.reset()
  end)

  it("respects max_count end to end", function()
    config.setup({ filetypes = { "javascript" }, suggestions = { max_count = 2 } })

    local lines = {}
    for i = 1, 10 do
      table.insert(lines, string.format("console.log(%d);", i))
    end
    local bufnr = t.make_buffer(lines, "javascript")

    expect.equal(#generator.generate(context_builder.capture(bufnr)), 2)

    vim.api.nvim_buf_delete(bufnr, { force = true })
    config.reset()
  end)
end)
