-- Acceptance ranker (ISS-018), scoring half.
--
-- Loads `ranker.json` produced by `pair-ranker train` and scores suggestions in
-- pure Lua. No Python at runtime, no dependency, no measurable latency.
--
-- The featurisation here MUST mirror pair_tools/ranker/train.py:featurise().
-- A test asserts the two agree to 1e-9 on fixtures.

local config = require("pair.config")

local M = {}

M._model = nil
M._loaded_from = nil

---@return string
function M.path()
  local cfg = config.get().ranker
  if cfg.path and cfg.path ~= "" then
    return cfg.path
  end
  return vim.fs.joinpath(vim.fn.stdpath("data"), "pair", "ranker.json")
end

---Load the model. Missing, empty or corrupt files are not an error: the plugin
---simply falls back to the hand-written confidences.
---@param path string|nil
---@return table|nil
function M.load(path)
  path = path or M.path()

  local fd = io.open(path, "r")
  if not fd then
    M._model = nil
    return nil
  end

  local raw = fd:read("*a")
  fd:close()

  local ok, decoded = pcall(vim.json.decode, raw)
  if not ok or type(decoded) ~= "table" or type(decoded.weights) ~= "table" then
    vim.schedule(function()
      vim.notify("pair.nvim: ranker.json is unreadable; using default confidences", vim.log.levels.WARN)
    end)
    M._model = nil
    return nil
  end

  M._model = decoded
  M._loaded_from = path
  return decoded
end

function M.unload()
  M._model = nil
  M._loaded_from = nil
end

---@return boolean
function M.is_loaded()
  return M._model ~= nil
end

---@return table|nil
function M.model()
  return M._model
end

---Mirror of train.py:featurise().
---@param suggestion table
---@param extra table|nil
---@return table<string, number>
function M.featurise(suggestion, extra)
  extra = extra or {}
  local model = M._model
  local features = {}

  local categorical = model and model.categorical or { "rule", "provider", "category", "severity", "lang" }
  local values = {
    rule = suggestion.rule,
    provider = suggestion.provider,
    category = suggestion.category,
    severity = suggestion.severity,
    lang = extra.lang,
  }

  for _, key in ipairs(categorical) do
    local value = values[key]
    if value and value ~= "" then
      features[key .. "=" .. value] = 1.0
    end
  end

  -- Interaction terms: a linear model cannot otherwise express "this rule is
  -- usually accepted, except in this language".
  for _, cross in ipairs(model and model.crosses or { { "rule", "lang" }, { "rule", "severity" } }) do
    local left, right = values[cross[1]], values[cross[2]]
    if left and right and left ~= "" and right ~= "" then
      features[cross[1] .. "=" .. left .. "&" .. cross[2] .. "=" .. right] = 1.0
    end
  end

  local text = suggestion.text or ""
  local numeric = {
    confidence = suggestion.confidence,
    line_len = #text,
    indent = #(text:match("^(%s*)") or ""),
    lnum_bucket = math.floor((suggestion.lnum or 1) / 50),
    buffer_lines_bucket = extra.buffer_lines and math.floor(extra.buffer_lines / 100) or nil,
    position_in_list = suggestion.index,
    has_fix = suggestion.fix and 1 or 0,
  }

  local scale = model and model.numeric_scale or {}
  for key, value in pairs(numeric) do
    if value ~= nil then
      features[key] = value * (scale[key] or 1.0)
    end
  end

  return features
end

---@param x number
---@return number
local function sigmoid(x)
  return 1.0 / (1.0 + math.exp(-x))
end

---Probability that this user accepts this suggestion.
---@param suggestion table
---@param extra table|nil
---@return number|nil nil when no model is loaded
function M.score(suggestion, extra)
  local model = M._model
  if not model then
    return nil
  end

  local total = model.intercept or 0
  for name, value in pairs(M.featurise(suggestion, extra)) do
    total = total + (model.weights[name] or 0) * value
  end

  return sigmoid(total)
end

---Replace `confidence` with the learned probability, where a model exists.
---@param suggestions table[]
---@param extra table|nil
---@return table[]
function M.apply(suggestions, extra)
  if not M._model then
    return suggestions
  end

  for _, suggestion in ipairs(suggestions) do
    local scored = M.score(suggestion, extra)
    if scored then
      suggestion.prior_confidence = suggestion.confidence
      suggestion.confidence = scored
      suggestion.scored_by = "ranker"
    end
  end

  return suggestions
end

return M
