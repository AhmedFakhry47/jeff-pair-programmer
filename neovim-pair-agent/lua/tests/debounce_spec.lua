local t = require("tests.harness")
local describe, it, expect = t.describe, t.it, t.expect

local Debouncer = require("pair.debounce")

describe("debounce", function()
  it("returns an instance whose methods are callable", function()
    local d = Debouncer.create(function() end, 10)
    expect.no_error(function()
      d:delay()
    end, "d:delay() was the original crash")
    expect.truthy(d:is_pending())
    d:dispose()
  end)

  it("rejects a non-function callback", function()
    expect.error(function()
      Debouncer.create("not a function", 10)
    end)
  end)

  it("coalesces rapid calls into a single invocation", function()
    local calls = 0
    local d = Debouncer.create(function()
      calls = calls + 1
    end, 20)

    d:delay()
    d:delay()
    d:delay()

    t.wait_for(200, function()
      return calls > 0
    end)
    -- Give any stray timers a chance to fire before asserting exactly one.
    vim.wait(60)

    expect.equal(calls, 1, "three rapid calls -> one invocation")
    d:dispose()
  end)

  it("does not fire after cancel()", function()
    local calls = 0
    local d = Debouncer.create(function()
      calls = calls + 1
    end, 20)

    d:delay()
    d:cancel()
    vim.wait(80)

    expect.equal(calls, 0)
    expect.falsy(d:is_pending())
    d:dispose()
  end)

  it("does not fire after dispose(), even if already scheduled", function()
    local calls = 0
    local d = Debouncer.create(function()
      calls = calls + 1
    end, 20)

    d:delay()
    d:dispose()
    vim.wait(80)

    expect.equal(calls, 0)
  end)

  it("call() invokes immediately and clears the pending timer", function()
    local calls = 0
    local d = Debouncer.create(function()
      calls = calls + 1
    end, 1000)

    d:delay()
    d:call()

    expect.equal(calls, 1)
    expect.falsy(d:is_pending())
    d:dispose()
  end)

  it("reports 0 remaining time when idle", function()
    local d = Debouncer.create(function() end, 50)
    expect.equal(d:get_remaining(), 0)
    d:dispose()
  end)

  it("survives a callback that throws", function()
    local d = Debouncer.create(function()
      error("boom")
    end, 10)

    expect.no_error(function()
      d:delay()
      vim.wait(80)
    end, "errors are caught, not propagated into the timer loop")
    d:dispose()
  end)
end)
