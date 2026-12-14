-- Configuration entry point.
-- Owns the merged, validated runtime configuration.

local defaults = require("pair.config.default")

-- `vim.islist` landed in 0.10; keep 0.9 working.
local islist = vim.islist or vim.tbl_islist

local Config = {}

-- Active configuration. Starts as a copy of the defaults so that reading the
-- config before `setup()` is always safe.
Config._active = vim.deepcopy(defaults)

---Deep-merge user options over the defaults.
---Lists are replaced wholesale (so users can shrink `filetypes`), maps are merged.
---@param base table
---@param override table|nil
---@return table
local function merge(base, override)
  if type(override) ~= "table" then
    return vim.deepcopy(base)
  end

  local out = vim.deepcopy(base)
  for key, value in pairs(override) do
    local current = out[key]
    if type(value) == "table" and type(current) == "table" and not islist(value) then
      out[key] = merge(current, value)
    else
      out[key] = vim.deepcopy(value)
    end
  end
  return out
end

local function clamp(value, lo, hi)
  return math.max(lo, math.min(hi, value))
end

---Validate and normalise a merged config in place.
---Invalid values are corrected rather than fatal, with a single warning each.
---@param cfg table
---@return table cfg
---@return string[] warnings
local function validate(cfg)
  local warnings = {}

  local function warn(fmt, ...)
    table.insert(warnings, string.format(fmt, ...))
  end

  if type(cfg.delay_ms) ~= "number" or cfg.delay_ms < 0 then
    warn("delay_ms must be a non-negative number, using %d", defaults.delay_ms)
    cfg.delay_ms = defaults.delay_ms
  end

  if type(cfg.filetypes) ~= "table" then
    warn("filetypes must be a list of strings, using defaults")
    cfg.filetypes = vim.deepcopy(defaults.filetypes)
  end

  -- Normalise filetypes into a lookup set for O(1) checks, keeping the list.
  cfg._filetype_set = {}
  for _, ft in ipairs(cfg.filetypes) do
    if type(ft) == "string" then
      cfg._filetype_set[ft] = true
    else
      warn("ignoring non-string filetype entry: %s", tostring(ft))
    end
  end

  if type(cfg.ui.width) ~= "number" or cfg.ui.width <= 0 then
    warn("ui.width must be > 0, using %s", tostring(defaults.ui.width))
    cfg.ui.width = defaults.ui.width
  end
  -- Accept both fractions (0.4) and absolute columns (60).
  if cfg.ui.width <= 1 then
    cfg.ui.width = clamp(cfg.ui.width, 0.1, 1.0)
  end

  if type(cfg.ui.height) ~= "number" or cfg.ui.height < 3 then
    warn("ui.height must be >= 3, using %d", defaults.ui.height)
    cfg.ui.height = defaults.ui.height
  end

  if cfg.ui.position ~= "left" and cfg.ui.position ~= "right" then
    warn('ui.position must be "left" or "right", using "%s"', defaults.ui.position)
    cfg.ui.position = defaults.ui.position
  end

  local conf = cfg.suggestions.minimum_confidence
  if type(conf) ~= "number" or conf < 0 or conf > 1 then
    warn("suggestions.minimum_confidence must be within [0,1], using %s", tostring(defaults.suggestions.minimum_confidence))
    cfg.suggestions.minimum_confidence = defaults.suggestions.minimum_confidence
  end

  if type(cfg.suggestions.max_count) ~= "number" or cfg.suggestions.max_count < 1 then
    warn("suggestions.max_count must be >= 1, using %d", defaults.suggestions.max_count)
    cfg.suggestions.max_count = defaults.suggestions.max_count
  end

  cfg._disabled_rules = {}
  for _, id in ipairs(cfg.suggestions.disabled_rules or {}) do
    cfg._disabled_rules[id] = true
  end

  if type(cfg.providers) ~= "table" or #cfg.providers == 0 then
    warn("providers must be a non-empty list, using { \"rules\" }")
    cfg.providers = { "rules" }
  end

  local valid_depth = { buffer = true, file = true, project = true }
  if not valid_depth[cfg.analysis.depth] then
    warn('analysis.depth must be "buffer", "file" or "project", using "%s"', defaults.analysis.depth)
    cfg.analysis.depth = defaults.analysis.depth
  end

  return cfg, warnings
end

---Apply user options. Safe to call repeatedly (last call wins).
---@param opts table|nil
---@return table config
---@return string[] warnings
function Config.setup(opts)
  local merged = merge(defaults, opts)
  local cfg, warnings = validate(merged)
  Config._active = cfg
  return cfg, warnings
end

-- Backwards-compatible alias: older docs/code called this `set_default`.
Config.set_default = Config.setup

---@return table the active configuration
function Config.get()
  return Config._active
end

---Reset to pristine defaults (used by tests).
function Config.reset()
  Config._active = select(1, validate(vim.deepcopy(defaults)))
  return Config._active
end

---@param ft string
---@return boolean
function Config.supports_filetype(ft)
  if not ft or ft == "" then
    return false
  end
  return Config._active._filetype_set[ft] == true
end

Config.defaults = defaults

-- Make `require("pair.config")` usable as a table of values too.
return setmetatable(Config, {
  __index = function(_, key)
    return Config._active[key]
  end,
})
