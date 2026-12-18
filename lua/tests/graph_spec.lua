-- ISS-026 / ISS-027: function graph and the rules built on it.

local t = require("tests.harness")
local describe, it, expect = t.describe, t.it, t.expect

local config = require("pair.config")
local graph = require("pair.core.graph")
local structural = require("pair.core.structural_rules")
local context_builder = require("pair.core.context_builder")

local LUA_SAMPLE = {
  "local function helper(x)",
  "  return x * 2",
  "end",
  "",
  "local function orphan(y)",
  "  return y",
  "end",
  "",
  "local M = {}",
  "",
  "function M.run(a, b, c, d, e, f)",
  "  for _, i in ipairs(a) do",
  "    for _, j in ipairs(b) do",
  "      if i == j then",
  "        helper(i)",
  "      end",
  "    end",
  "  end",
  "end",
  "",
  "return M",
}

local PY_SAMPLE = {
  "def outer(a, b, c, d, e, f, g):",
  "    for i in range(10):",
  "        for j in range(10):",
  "            if i > j:",
  "                print(helper(i))",
  "    return 1",
  "",
  "",
  "def helper(x):",
  "    return x * 2",
}

local function with_buffer(lines, ft, fn)
  local bufnr = t.make_buffer(lines, ft)
  local ok, err = pcall(fn, bufnr)
  graph.forget(bufnr)
  vim.api.nvim_buf_delete(bufnr, { force = true })
  if not ok then
    error(err)
  end
end

describe("function graph", function()
  it("finds functions, ranges and parameters (treesitter backend)", function()
    with_buffer(LUA_SAMPLE, "lua", function(bufnr)
      local g = graph.build(bufnr)

      expect.equal(g.source, "treesitter", "lua has a bundled parser")
      expect.truthy(g.accurate)
      expect.equal(#g.functions, 3)

      local run = g.by_name["M.run"]
      expect.truthy(run, "named module function found")
      expect.equal(run.params, 6)
      expect.equal(run.start_lnum, 11)
      expect.equal(run.end_lnum, 19)
    end)
  end)

  it("measures nesting depth and nested loops", function()
    with_buffer(LUA_SAMPLE, "lua", function(bufnr)
      local run = graph.build(bufnr).by_name["M.run"]
      expect.truthy(run.max_depth >= 3, "for > for > if is at least 3 deep")
      expect.equal(#run.nested_loops, 1, "exactly one inner loop, not double-counted")
      expect.equal(run.nested_loops[1], 13)
    end)
  end)

  it("records call edges in both directions", function()
    with_buffer(LUA_SAMPLE, "lua", function(bufnr)
      local g = graph.build(bufnr)
      expect.truthy(vim.tbl_contains(g.by_name["M.run"].calls, "helper"))
      expect.truthy(vim.tbl_contains(g.by_name["helper"].called_by, "M.run"))
      expect.equal(#g.by_name["orphan"].called_by, 0)
    end)
  end)

  it("falls back to the heuristic backend without a parser", function()
    with_buffer(PY_SAMPLE, "python", function(bufnr)
      local g = graph.build(bufnr)

      -- On a machine with :TSInstall python this is the accurate backend; on a
      -- stock Neovim it is the heuristic one. Both must produce a usable graph.
      expect.truthy(g.source == "treesitter" or g.source == "heuristic")
      expect.equal(#g.functions, 2)

      local outer = g.by_name["outer"]
      expect.equal(outer.params, 7)
      expect.equal(outer.start_lnum, 1)
      expect.truthy(#outer.nested_loops >= 1, "the inner for must be detected")
      expect.truthy(vim.tbl_contains(outer.calls, "helper"))
    end)
  end)

  it("both backends agree on a fixture where both work (ISS-026 AC)", function()
    -- Lua has a bundled parser, so the same file can be analysed twice and the
    -- heuristic checked against ground truth.
    with_buffer(LUA_SAMPLE, "lua", function(bufnr)
      local ts = graph.build(bufnr, { backend = "treesitter" })
      local heur = graph.build(bufnr, { backend = "heuristic" })

      expect.equal(ts.source, "treesitter")
      expect.equal(heur.source, "heuristic")
      expect.equal(#heur.functions, #ts.functions, "same number of functions")

      for _, fn in ipairs(ts.functions) do
        local other = heur.by_name[fn.name]
        expect.truthy(other, "heuristic also found " .. fn.name)
        expect.equal(other.start_lnum, fn.start_lnum, fn.name .. " start line")
        expect.equal(other.params, fn.params, fn.name .. " parameter count")
        -- End lines may differ by the closing delimiter; allow one line.
        expect.truthy(
          math.abs(other.end_lnum - fn.end_lnum) <= 1,
          string.format("%s end line: treesitter %d vs heuristic %d", fn.name, fn.end_lnum, other.end_lnum)
        )
      end

      -- Both must spot the nested loop, which is the performance signal.
      expect.truthy(#ts.by_name["M.run"].nested_loops >= 1)
      expect.truthy(#heur.by_name["M.run"].nested_loops >= 1)
    end)
  end)

  it("finds functions in JavaScript and Go via the heuristic backend", function()
    with_buffer(
      {
        "function handleRequest(req, res, next) {",
        "  if (req) {",
        "    return next();",
        "  }",
        "}",
      },
      "javascript",
      function(bufnr)
        local g = graph.build(bufnr, { backend = "heuristic" })
        expect.equal(#g.functions, 1)
        expect.equal(g.functions[1].name, "handleRequest")
        expect.equal(g.functions[1].params, 3)
      end
    )

    with_buffer(
      {
        "func Process(items []string, opts Options) error {",
        "  for _, item := range items {",
        "    _ = item",
        "  }",
        "  return nil",
        "}",
      },
      "go",
      function(bufnr)
        local g = graph.build(bufnr, { backend = "heuristic" })
        expect.equal(#g.functions, 1)
        expect.equal(g.functions[1].name, "Process")
      end
    )
  end)

  it("caches per changedtick", function()
    with_buffer(LUA_SAMPLE, "lua", function(bufnr)
      local first = graph.build(bufnr)
      expect.equal(first, graph.build(bufnr), "same table means the cache was hit")

      vim.api.nvim_buf_set_lines(bufnr, 0, 0, false, { "-- touched" })
      expect.truthy(graph.build(bufnr) ~= first, "a change must invalidate it")
    end)
  end)

  it("returns an empty graph for an unknown language, never an error", function()
    with_buffer({ "???" }, "definitely_not_a_language", function(bufnr)
      local g
      expect.no_error(function()
        g = graph.build(bufnr)
      end)
      expect.same(g.functions, {})
      expect.equal(g.source, "none")
    end)
  end)

  it("handles a large buffer, and caches the result", function()
    local lines = {}
    for i = 1, 400 do
      vim.list_extend(lines, {
        string.format("local function f%d(a, b)", i),
        "  if a then",
        "    return b",
        "  end",
        "end",
      })
    end

    with_buffer(lines, "lua", function(bufnr)
      local started = vim.uv.hrtime()
      local g = graph.build(bufnr)
      local cold = (vim.uv.hrtime() - started) / 1e6

      expect.equal(#g.functions, 400, "every function found in 2000 lines")

      -- A second build at the same changedtick must not re-parse.
      local again = vim.uv.hrtime()
      graph.build(bufnr)
      local warm = (vim.uv.hrtime() - again) / 1e6
      expect.truthy(warm < math.max(1, cold / 4), string.format("cached rebuild %.2fms vs %.1fms cold", warm, cold))

      -- A ceiling for catastrophe only. This used to assert 50ms, which is
      -- what the machine I wrote it on takes - a shared CI runner is several
      -- times slower and the test failed there for reasons that had nothing
      -- to do with the code. Real latency tracking belongs in `make eval`,
      -- which records p50 and p95 and fails on regression against a
      -- committed baseline.
      expect.truthy(cold < 2000, string.format("graph took %.0fms on 2000 lines", cold))
    end)
  end)
end)

describe("structural rules", function()
  local function run_rules(lines, ft, opts)
    config.setup(vim.tbl_deep_extend("force", { filetypes = { ft } }, opts or {}))
    local found = {}
    with_buffer(lines, ft, function(bufnr)
      local context = context_builder.capture(bufnr)
      for _, rule in ipairs(structural.all) do
        for _, s in ipairs(rule.run(context)) do
          table.insert(found, s)
        end
      end
    end)
    config.reset()
    return found
  end

  local function by_rule(found, id)
    local out = {}
    for _, s in ipairs(found) do
      if s.rule == id then
        table.insert(out, s)
      end
    end
    return out
  end

  it("R011 reports the parameter count it measured", function()
    local found = by_rule(run_rules(LUA_SAMPLE, "lua"), "R011")
    expect.equal(#found, 1)
    expect.matches(found[1].title, "6 parameters")
    expect.matches(found[1].reason, "limit 5", "the threshold is stated, so the user can judge")
  end)

  it("R013 flags a nested loop as a performance issue", function()
    local found = by_rule(run_rules(LUA_SAMPLE, "lua"), "R013")
    expect.equal(#found, 1)
    expect.equal(found[1].category, "performance")
    expect.equal(found[1].severity, "warning")
  end)

  it("R015 flags a private orphan but not public API", function()
    local found = by_rule(run_rules(LUA_SAMPLE, "lua"), "R015")
    local names = {}
    for _, s in ipairs(found) do
      names[s.text] = true
    end

    expect.truthy(names["orphan"], "a file-private function with no callers")
    expect.falsy(names["M.run"], "dotted names are public API, not dead code")
    expect.falsy(names["helper"], "helper is called by M.run")
  end)

  it("R015 only fires when privacy is provable (regression)", function()
    -- Installing the JavaScript parser switched the graph to the accurate
    -- backend, which enabled R015 on JS - where it flagged `export function`
    -- as dead code. Privacy must be determined, not inferred from the name.
    local exported_js = {
      "export function formatBytes(bytes) {",
      "  return String(bytes);",
      "}",
    }
    local plain_js = {
      "function helper(a) {",
      "  return a;",
      "}",
    }

    expect.equal(#by_rule(run_rules(exported_js, "javascript"), "R015"), 0, "exported JS is API")
    expect.equal(#by_rule(run_rules(plain_js, "javascript"), "R015"), 0, "module.exports is invisible, so stay silent")

    -- Lua `local function` is provably private, so it is still reported.
    local lua_private = {
      "local function orphan(x)",
      "  return x",
      "end",
      "",
      "return {}",
    }
    expect.equal(#by_rule(run_rules(lua_private, "lua"), "R015"), 1, "local function with no callers")

    -- A Lua global function is not provably private.
    local lua_global = {
      "function orphan(x)",
      "  return x",
      "end",
    }
    expect.equal(#by_rule(run_rules(lua_global, "lua"), "R015"), 0, "a global is not file-private")
  end)

  it("R014 names the call in its reason (regression)", function()
    -- Read `bare`, an undefined global, so every R014 reason said
    -- "nil() is expensive...". Invisible to the test suite because nothing
    -- asserted the reason text - and visible to every user who read the panel.
    local findings = run_rules({
      "def handler(rows):",
      "    for row in rows:",
      "        payload = json.loads(row)",
      "    return rows",
    }, "python")

    local r014 = by_rule(findings, "R014")
    expect.equal(#r014, 1, "json.loads in a loop")
    expect.matches(r014[1].reason, "json%.loads%(%) is expensive", "the reason names the call")
    expect.falsy(r014[1].reason:match("nil%(%)"), "never the string nil")
  end)

  it("R015 does not call __init__ dead code (regression)", function()
    -- Reported on a real file: the only thing the tool had to say about a
    -- broken neural-network class was that its constructor was never called.
    local findings = run_rules({
      "class NeuralNetwork:",
      "    def __init__(self, size):",
      "        self.size = size",
      "",
      "    def _helper(self):",
      "        return self.size",
    }, "python")

    expect.equal(#by_rule(findings, "R015"), 0, "dunders are called by the language, methods via instances")
  end)

  it("R017 catches a method nested inside another function", function()
    -- The real case was `def forward` indented one level too far, landing
    -- inside __init__. Expressed in Lua so CI, which has no python parser,
    -- actually runs it.
    local findings = run_rules({
      "local M = {}",
      "function M.setup(self, opts)",
      "  function M.forward(self, x)",
      "    return x",
      "  end",
      "  return opts",
      "end",
    }, "lua")

    local r017 = by_rule(findings, "R017")
    expect.equal(#r017, 1)
    expect.matches(r017[1].reason, "indent", "says what the likely cause is")
  end)

  it("R017 leaves a genuine closure alone", function()
    local findings = run_rules({
      "local function outer(items)",
      "  local function key(item)",
      "    return item.name",
      "  end",
      "  return key(items)",
      "end",
    }, "lua")

    expect.equal(#by_rule(findings, "R017"), 0, "no self, no claim")
  end)

  -- These need the accurate (treesitter) graph. Lua is the only language
  -- whose parser Neovim always ships, so the fixtures are Lua: on CI there is
  -- no python parser and a python fixture would silently assert nothing.
  it("R018 reports where the file stops parsing", function()
    local findings = run_rules({
      "local M = {}",
      "local broken = ",
      "function M.f()",
      "  return 1",
      "end",
    }, "lua")

    local r018 = by_rule(findings, "R018")
    expect.equal(#r018, 1)
    expect.truthy(r018[1].lnum >= 2, "points at or after the line the parse broke on")
    expect.matches(r018[1].reason, "unreliable", "says the other findings are suspect")
  end)

  it("R018 is silent on a file that parses", function()
    local findings = run_rules({ "local function f(a)", "  return a", "end" }, "lua")
    expect.equal(#by_rule(findings, "R018"), 0)
  end)

  it("R019 reports a parameter the body never mentions", function()
    local findings = run_rules({
      "local function transform(rows, mode)",
      "  return rows",
      "end",
    }, "lua")

    local r019 = by_rule(findings, "R019")
    expect.equal(#r019, 1)
    expect.matches(r019[1].title, "mode", "names the parameter")
  end)

  it("R019 leaves self and _ alone", function()
    local findings = run_rules({
      "local M = {}",
      "function M.method(self, _unused, used)",
      "  return used",
      "end",
    }, "lua")

    expect.equal(#by_rule(findings, "R019"), 0, "self is the receiver, _ means deliberately unused")
  end)

  it("R010 and R012 respect their thresholds", function()
    local long = {}
    for i = 1, 80 do
      table.insert(long, "  local x" .. i .. " = " .. i)
    end
    table.insert(long, 1, "local function big()")
    table.insert(long, "end")

    expect.equal(#by_rule(run_rules(long, "lua"), "R010"), 1, "81 lines exceeds the default 60")
    expect.equal(
      #by_rule(run_rules(long, "lua", { structural = { max_function_lines = 500 } }), "R010"),
      0,
      "raising the threshold silences it"
    )
  end)

  it("stays inside the per-rule time budget (ISS-027 AC)", function()
    local lines = {}
    for i = 1, 400 do
      vim.list_extend(lines, {
        string.format("local function f%d(a, b)", i),
        "  for _, x in ipairs(a) do",
        "    if x then",
        "      return b",
        "    end",
        "  end",
        "end",
      })
    end

    config.setup({ filetypes = { "lua" } })
    with_buffer(lines, "lua", function(bufnr)
      local context = context_builder.capture(bufnr)
      graph.build(bufnr) -- warm the cache, as a real cycle would

      for _, rule in ipairs(structural.all) do
        local started = vim.uv.hrtime()
        rule.run(context)
        local elapsed = (vim.uv.hrtime() - started) / 1e6
        expect.truthy(elapsed < 5, string.format("%s took %.2fms on 2800 lines, budget 5ms", rule.id, elapsed))
      end
    end)
    config.reset()
  end)

  it("reports nothing on clean code", function()
    local clean = {
      "local function add(a, b)",
      "  return a + b",
      "end",
      "",
      "return { add = add }",
    }
    -- `add` is referenced in the return table, not called, so R015 may fire;
    -- everything else must stay silent.
    local found = run_rules(clean, "lua")
    for _, s in ipairs(found) do
      expect.truthy(s.rule == "R015", "unexpected finding on clean code: " .. s.rule .. " " .. s.title)
    end
  end)

  it("can be disabled entirely, via the provider", function()
    -- The provider is what consults the flag, so test it there rather than
    -- calling the rules directly.
    local generator = require("pair.core.recommendation_generator")
    local bufnr = t.make_buffer(LUA_SAMPLE, "lua")

    config.setup({ filetypes = { "lua" }, suggestions = { max_count = 50 } })
    local with = generator.generate(context_builder.capture(bufnr))

    config.setup({ filetypes = { "lua" }, suggestions = { max_count = 50 }, structural = { enabled = false } })
    graph.forget(bufnr)
    local without = generator.generate(context_builder.capture(bufnr))

    local function has_structural(list)
      for _, s in ipairs(list) do
        if s.rule:match("^R01") then
          return true
        end
      end
      return false
    end

    expect.truthy(has_structural(with), "enabled: structural findings present")
    expect.falsy(has_structural(without), "disabled: none at all")

    graph.forget(bufnr)
    vim.api.nvim_buf_delete(bufnr, { force = true })
    config.reset()
  end)
end)
