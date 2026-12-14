-- `pair.core` aggregator.
-- `require("pair.core")` previously failed because this file did not exist.

local M = {}

M.agent = require("pair.core.agent")
M.context_builder = require("pair.core.context_builder")
M.recommendation_generator = require("pair.core.recommendation_generator")
M.rules = require("pair.core.rules")
M.state_manager = require("pair.core.state_manager")
M.telemetry = require("pair.core.telemetry")

---Initialise core subsystems. Called by `pair.setup()`.
function M.initialize()
  M.state_manager.initialize()
  M.telemetry.initialize()
  return M
end

function M.register_hooks()
  M.agent.register_hooks()
end

return M
