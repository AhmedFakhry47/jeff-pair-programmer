-- ISS-012 (async pipeline) + ISS-014 (provider abstraction)

local t = require("tests.harness")
local describe, it, expect = t.describe, t.it, t.expect

local config = require("pair.config")
local providers = require("pair.providers")
local generator = require("pair.core.recommendation_generator")
local pair = require("pair")
local agent = require("pair.core.agent")
local state = require("pair.core.state_manager")

---Build a provider that answers after `delay_ms` (0 = synchronous).
local function fake_provider(name, suggestions, delay_ms, opts)
  opts = opts or {}
  return {
    name = name,
    synchronous = delay_ms == 0,
    calls = 0,
    cancelled = 0,
    supports = function()
      return opts.supports ~= false
    end,
    -- The contract is a dot-call with exactly (context, callback).
    generate = function(_context, callback)
      if opts.throws then
        error("provider exploded")
      end
      if delay_ms == 0 then
        callback(nil, suggestions)
      elseif not opts.never_answers then
        vim.fn.timer_start(delay_ms, function()
          callback(nil, suggestions)
        end)
      end
    end,
    cancel = function() end,
  }
end

local function suggestion(rule, lnum)
  return {
    rule = rule,
    title = rule,
    category = "style",
    severity = "info",
    confidence = 0.9,
    lnum = lnum,
    text = "x",
    reason = "r",
  }
end

local function ctx()
  return { buffer = { lines = { "x" }, line_count = 1 }, metadata = { language = "lua" } }
end

describe("providers", function()
  it("registers the built-in rules provider", function()
    providers.initialize()
    expect.truthy(providers.get("rules"))
    expect.truthy(vim.tbl_contains(providers.list(), "rules"))
  end)

  it("rejects a malformed provider", function()
    local ok, err = providers.register({ name = "bad" })
    expect.falsy(ok)
    expect.matches(err, "must implement")

    local ok2, err2 = providers.register({ generate = function() end })
    expect.falsy(ok2)
    expect.matches(err2, "string `name`")
  end)

  it("defaults to rules only, so upgrades do not change behaviour", function()
    config.reset()
    expect.same(config.get().providers, { "rules" })
  end)

  it("merges suggestions from two providers", function()
    config.setup({ providers = { "rules", "fake_a", "fake_b" }, suggestions = { max_count = 50 } })
    providers.initialize()
    providers.register(fake_provider("fake_a", { suggestion("A1", 1) }, 0))
    providers.register(fake_provider("fake_b", { suggestion("B1", 2) }, 0))

    local out = generator.generate(ctx())
    local rules_seen = {}
    for _, s in ipairs(out) do
      rules_seen[s.rule] = s.provider
    end

    expect.equal(rules_seen["A1"], "fake_a", "provider attribution is recorded")
    expect.equal(rules_seen["B1"], "fake_b")

    providers.unregister("fake_a")
    providers.unregister("fake_b")
    config.reset()
  end)

  it("isolates a provider that throws", function()
    config.setup({ providers = { "boom", "fake_ok" }, suggestions = { max_count = 50 } })
    providers.initialize()
    providers.register(fake_provider("boom", {}, 0, { throws = true }))
    providers.register(fake_provider("fake_ok", { suggestion("OK1", 1) }, 0))

    local out = generator.generate(ctx())
    expect.equal(#out, 1, "the healthy provider's suggestions survive")
    expect.equal(out[1].rule, "OK1")

    providers.unregister("boom")
    providers.unregister("fake_ok")
    config.reset()
  end)

  it("skips a provider that does not support the context", function()
    config.setup({ providers = { "unsupported" } })
    providers.initialize()
    providers.register(fake_provider("unsupported", { suggestion("N", 1) }, 0, { supports = false }))

    expect.equal(#generator.generate(ctx()), 0)

    providers.unregister("unsupported")
    config.reset()
  end)

  it("ignores an unknown provider name", function()
    config.setup({ providers = { "rules", "does_not_exist" } })
    expect.no_error(function()
      generator.generate(ctx())
    end)
    config.reset()
  end)

  it("falls back to rules when providers is empty or invalid", function()
    local _, warnings = config.setup({ providers = {} })
    expect.same(config.get().providers, { "rules" })
    expect.truthy(#warnings >= 1)
    config.reset()
  end)
end)

describe("async pipeline", function()
  it("delivers asynchronous results through the callback", function()
    config.setup({ providers = { "slow" }, suggestions = { max_count = 50 } })
    providers.initialize()
    providers.register(fake_provider("slow", { suggestion("S1", 1) }, 30))

    local got
    local immediate = generator.generate(ctx(), function(_, suggestions)
      got = suggestions
    end)

    expect.equal(#immediate, 0, "async providers return nothing synchronously")
    expect.truthy(
      t.wait_for(500, function()
        return got ~= nil
      end),
      "callback should fire"
    )
    expect.equal(#got, 1)

    providers.unregister("slow")
    config.reset()
  end)

  it("does not block on a provider that never answers", function()
    config.setup({ providers = { "silent" }, provider_timeout_ms = 40, suggestions = { max_count = 50 } })
    providers.initialize()
    providers.register(fake_provider("silent", {}, 10, { never_answers = true }))

    local finished = false
    generator.generate(ctx(), function()
      finished = true
    end)

    expect.truthy(
      t.wait_for(600, function()
        return finished
      end),
      "the timeout must settle the cycle"
    )

    providers.unregister("silent")
    config.reset()
  end)

  it("still returns synchronously for the rules provider", function()
    config.reset()
    local bufnr = t.make_buffer({ "console.log(1);" }, "javascript")
    config.setup({ filetypes = { "javascript" } })
    expect.truthy(#generator.generate(require("pair.core.context_builder").capture(bufnr)) >= 1)
    vim.api.nvim_buf_delete(bufnr, { force = true })
    config.reset()
  end)
end)

describe("stale result rejection", function()
  it("discards a result when the buffer changed in flight", function()
    pair.setup({ filetypes = { "javascript" }, ui = { auto_open = false } })
    local bufnr = t.make_buffer({ "console.log(1);" }, "javascript")

    agent.analyze(bufnr)
    local before = #state.get_suggestions(bufnr)
    expect.truthy(before >= 1)

    -- A provider whose answer arrives after the user has typed.
    config.setup({ filetypes = { "javascript" }, providers = { "late" }, ui = { auto_open = false } })
    providers.initialize()
    providers.register(fake_provider("late", { suggestion("LATE", 1) }, 40))

    state.set_suggestions(bufnr, {})
    agent.analyze(bufnr)
    vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, { "const a = 1;" }) -- changedtick moves
    vim.wait(200)

    expect.equal(#state.get_suggestions(bufnr), 0, "the stale result must not be applied")

    providers.unregister("late")
    pair.detach(bufnr)
    vim.api.nvim_buf_delete(bufnr, { force = true })
    config.reset()
  end)

  it("supersedes an older in-flight request", function()
    pair.setup({ filetypes = { "javascript" }, ui = { auto_open = false } })
    local bufnr = t.make_buffer({ "console.log(1);" }, "javascript")

    agent.analyze(bufnr)
    agent.analyze(bufnr)
    agent.analyze(bufnr)

    expect.equal(vim.tbl_count(agent._requests), 1, "one in-flight request per buffer")

    pair.detach(bufnr)
    expect.falsy(agent._requests[bufnr], "detach clears the request")
    vim.api.nvim_buf_delete(bufnr, { force = true })
  end)
end)

describe("sidecar boundary (ISS-022)", function()
  it("no plugin source shells out to python or uv", function()
    local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h:h")
    local offenders = {}

    for _, dir in ipairs({ "/lua/pair", "/plugin" }) do
      local files = vim.fn.globpath(root .. dir, "**/*.lua", false, true)
      for _, file in ipairs(files) do
        local fd = io.open(file, "r")
        if fd then
          local content = fd:read("*a")
          fd:close()
          -- Comments legitimately mention the CLI; executable references do not.
          for _, pattern in ipairs({
            'vim%.system%([^)]*"python',
            'vim%.system%([^)]*"uv"',
            "os%.execute%([^)]*python",
            "io%.popen%([^)]*python",
          }) do
            if content:match(pattern) then
              table.insert(offenders, vim.fn.fnamemodify(file, ":t") .. " -> " .. pattern)
            end
          end
        end
      end
    end

    expect.equal(#offenders, 0, "the plugin must never require Python at runtime: " .. table.concat(offenders, ", "))
  end)

  it("the ranker reads data, it does not execute anything", function()
    local fd =
      io.open(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h") .. "/pair/core/ranker.lua", "r")
    local content = fd:read("*a")
    fd:close()
    expect.falsy(content:match("vim%.system"), "ranker must not spawn processes")
    expect.falsy(content:match("os%.execute"), "ranker must not spawn processes")
  end)
end)
