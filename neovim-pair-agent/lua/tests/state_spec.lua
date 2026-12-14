local t = require("tests.harness")
local describe, it, expect = t.describe, t.it, t.expect

local state = require("pair.core.state_manager")

describe("state_manager", function()
  it("initialises with a session id (no vim.fn.uuid)", function()
    expect.no_error(function()
      state.initialize()
    end, "load_default() previously called the non-existent vim.fn.uuid()")
    expect.equal(type(state.get_state().session.id), "string")
    expect.truthy(#state.get_state().session.id > 0)
  end)

  it("never returns nil state", function()
    state._data = nil
    expect.truthy(state.get_state() ~= nil)
  end)

  it("reports a non-negative, monotonic session duration", function()
    state.initialize()
    local first = state.session_duration_ms()
    vim.wait(15)
    local second = state.session_duration_ms()

    expect.truthy(first >= 0, "duration must never be negative")
    expect.truthy(second >= first, "duration must be monotonic")
  end)

  it("registers buffers idempotently", function()
    state.initialize()
    state.register_buffer(7, "lua")
    state.register_buffer(7, "lua")

    expect.equal(state.get_buffer_state(7).language, "lua")
    expect.equal(vim.tbl_count(state.get_state().buffers), 1)
  end)

  it("tracks accept/reject statistics and acceptance rate", function()
    state.initialize()
    state.accept_suggestion(1, { rule = "R001", lnum = 2 })
    state.accept_suggestion(1, { rule = "R002", lnum = 3 })
    state.reject_suggestion(1, { rule = "R003", lnum = 4 })

    local stats = state.get_statistics()
    expect.equal(stats.accepted, 2)
    expect.equal(stats.rejected, 1)
    expect.truthy(math.abs(stats.acceptance_rate - (2 / 3)) < 1e-9)
  end)

  it("reports a zero acceptance rate before any review", function()
    state.initialize()
    expect.equal(state.get_statistics().acceptance_rate, 0)
  end)

  it("records the last action", function()
    state.initialize()
    state.reject_suggestion(3, { rule = "R004", lnum = 9 })

    local last = state.get_state().last_action
    expect.equal(last.type, "rejected")
    expect.equal(last.rule, "R004")
    expect.equal(last.lnum, 9)
  end)

  it("persists preferences (the old version assigned the key to itself)", function()
    state.initialize()
    state.update_preferences("theme", "dark")
    expect.equal(state.get_preference("theme"), "dark")
  end)

  it("pauses and resumes", function()
    state.initialize()
    expect.falsy(state.is_ignoring())
    state.ignore_all(1)
    expect.truthy(state.is_ignoring())
    state.resume()
    expect.falsy(state.is_ignoring())
  end)

  it("cleans up buffer state so long sessions do not grow unbounded", function()
    state.initialize()
    state.register_buffer(11, "lua")
    state.cleanup_buffer(11)
    expect.same(state.get_buffer_state(11), {})
    expect.equal(vim.tbl_count(state.get_state().buffers), 0)
  end)

  it("treats bufnr 0 as the current buffer", function()
    state.initialize()
    local current = vim.api.nvim_get_current_buf()

    state.register_buffer(0, "lua")
    expect.equal(state.get_buffer_state(current).language, "lua", "0 resolved to the current buffer")

    state.set_suggestions(0, { { rule = "R001" } })
    expect.equal(#state.get_suggestions(current), 1)
    expect.equal(#state.get_suggestions(0), 1, "0 and the real handle agree")

    state.cleanup_buffer(0)
    expect.same(state.get_buffer_state(current), {})
  end)

  it("stores and returns suggestions per buffer", function()
    state.initialize()
    state.set_suggestions(5, { { rule = "R001" }, { rule = "R002" } })

    expect.equal(#state.get_suggestions(5), 2)
    expect.equal(state.get_buffer_state(5).suggestions_count, 2)
    expect.equal(state.get_statistics().total_suggestions, 2)
    expect.same(state.get_suggestions(999), {}, "unknown buffers return an empty list")
  end)
end)
