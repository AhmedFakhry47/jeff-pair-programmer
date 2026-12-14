-- `pair.ui` aggregator.

local rendering_engine = require("pair.ui.rendering_engine")

local M = {}

M.rendering_engine = rendering_engine

M.setup = rendering_engine.setup
M.open = rendering_engine.open
M.close = rendering_engine.close
M.toggle = rendering_engine.toggle
M.render = rendering_engine.render
M.show_recommendations = rendering_engine.show_recommendations
M.is_open = rendering_engine.is_open
M.dispose = rendering_engine.dispose

return M
