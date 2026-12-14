local t = require("tests.harness")
local describe, it, expect = t.describe, t.it, t.expect

local rules = require("pair.core.rules")

---Build a minimal context without touching a real buffer.
local function ctx(lines, language)
  return {
    buffer = { lines = lines, line_count = #lines },
    metadata = { language = language },
  }
end

describe("rules", function()
  describe("R001 debug statements", function()
    it("flags console.log in javascript", function()
      local found = rules.debug_statements(ctx({ "const a = 1;", "console.log(a);" }, "javascript"))
      expect.equal(#found, 1)
      expect.equal(found[1].lnum, 2)
      expect.equal(found[1].rule, "R001")
    end)

    it("ignores commented-out debug statements", function()
      local found = rules.debug_statements(ctx({ "// console.log(a);" }, "javascript"))
      expect.equal(#found, 0)
    end)

    it("flags print() in lua and python", function()
      expect.equal(#rules.debug_statements(ctx({ "print('x')" }, "lua")), 1)
      expect.equal(#rules.debug_statements(ctx({ "print('x')" }, "python")), 1)
    end)

    it("returns nothing for an unknown language", function()
      expect.equal(#rules.debug_statements(ctx({ "console.log(1)" }, "cobol")), 0)
    end)

    it("reports each offending line once, not once per pattern", function()
      local found = rules.debug_statements(ctx({ "console.log(1); debugger;" }, "javascript"))
      expect.equal(#found, 1)
    end)
  end)

  describe("R002 unowned TODO", function()
    it("flags a bare TODO", function()
      local found = rules.unowned_todo(ctx({ "-- TODO: fix this" }, "lua"))
      expect.equal(#found, 1)
      expect.matches(found[1].title, "TODO")
    end)

    it("accepts an owned TODO", function()
      expect.equal(#rules.unowned_todo(ctx({ "-- TODO(jeff): fix this" }, "lua")), 0)
      expect.equal(#rules.unowned_todo(ctx({ "-- FIXME(#12): fix" }, "lua")), 0)
    end)

    it("finds FIXME and XXX too", function()
      expect.equal(#rules.unowned_todo(ctx({ "# FIXME broken" }, "python")), 1)
      expect.equal(#rules.unowned_todo(ctx({ "# XXX hack" }, "python")), 1)
    end)
  end)

  describe("R003 long functions", function()
    it("ignores short functions", function()
      local lines = { "function small()", "  return 1", "end" }
      expect.equal(#rules.long_functions(ctx(lines, "lua")), 0)
    end)

    it("flags a function longer than the threshold", function()
      local lines = { "function big()" }
      for i = 1, 70 do
        table.insert(lines, "  local x" .. i .. " = " .. i)
      end
      table.insert(lines, "end")

      local found = rules.long_functions(ctx(lines, "lua"))
      expect.equal(#found, 1)
      expect.equal(found[1].lnum, 1)
    end)
  end)

  describe("R004 loose equality", function()
    it("flags == in javascript", function()
      local found = rules.loose_equality(ctx({ "if (a == b) {}" }, "javascript"))
      expect.equal(#found, 1)
    end)

    it("accepts strict equality", function()
      expect.equal(#rules.loose_equality(ctx({ "if (a === b) {}" }, "javascript")), 0)
      expect.equal(#rules.loose_equality(ctx({ "if (a !== b) {}" }, "javascript")), 0)
    end)

    it("does not apply to lua", function()
      expect.equal(#rules.loose_equality(ctx({ "if a == b then end" }, "lua")), 0)
    end)
  end)

  describe("R005 risky eval", function()
    it("flags eval and dynamic Function construction", function()
      expect.equal(#rules.risky_eval(ctx({ "eval(userInput)" }, "javascript")), 1)
      expect.equal(#rules.risky_eval(ctx({ "new Function('return 1')" }, "javascript")), 1)
      expect.equal(#rules.risky_eval(ctx({ "os.execute(cmd)" }, "lua")), 1)
    end)

    it("does not flag identifiers merely containing 'eval'", function()
      expect.equal(#rules.risky_eval(ctx({ "const retrieval = get();" }, "javascript")), 0)
    end)

    it("marks findings as security errors", function()
      local found = rules.risky_eval(ctx({ "eval(x)" }, "javascript"))
      expect.equal(found[1].category, "security")
      expect.equal(found[1].severity, "error")
    end)
  end)

  describe("trailing comments", function()
    it("does not match code patterns inside a trailing comment", function()
      expect.equal(#rules.risky_eval(ctx({ 'return retrieval(id); // contains "eval("' }, "javascript")), 0)
      expect.equal(#rules.loose_equality(ctx({ "return a === b; // not ==" }, "javascript")), 0)
      expect.equal(#rules.debug_statements(ctx({ "return x; // console.log(x) was here" }, "javascript")), 0)
      expect.equal(#rules.debug_statements(ctx({ "return x  -- print(x) was here" }, "lua")), 0)
    end)

    it("still matches real code on a line that also has a comment", function()
      local found = rules.loose_equality(ctx({ "if (a == b) { // compare them" }, "javascript"))
      expect.equal(#found, 1)
      expect.equal(found[1].text, "if (a == b) { // compare them", "the reported text is the real line")
      expect.equal(found[1].fix.start_col, 6, "the fix still targets the operator")
    end)

    it("ignores a comment marker inside a string literal", function()
      -- The "//" here is part of a URL, not a comment, so the == after it is
      -- real code and must still be flagged.
      local found = rules.loose_equality(ctx({ 'if (url == "https://x.dev") {' }, "javascript"))
      expect.equal(#found, 1)
    end)

    it("keeps finding TODOs, which live in comments by definition", function()
      expect.equal(#rules.unowned_todo(ctx({ "const x = 1; // TODO: fix" }, "javascript")), 1)
    end)
  end)

  it("registers every rule in the `all` table", function()
    expect.equal(#rules.all, 5)
    for _, rule in ipairs(rules.all) do
      expect.equal(type(rule.run), "function", rule.id)
    end
  end)
end)
