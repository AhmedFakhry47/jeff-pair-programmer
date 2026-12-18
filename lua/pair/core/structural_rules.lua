-- Structural, performance and smell rules (ISS-027).
--
-- These operate on the function graph rather than single lines, so they can see
-- properties of a *range*: length, parameter count, nesting, loop structure and
-- in-file call edges.
--
-- Design rule: every finding reports the measurement, not just a verdict.
-- "82 lines, limit 60" lets the reader judge; "function too long" does not.
-- Nothing here asks a model for an opinion.

local config = require("pair.config")
local graph_builder = require("pair.core.graph")

local M = {}

---@param context table
---@return table|nil
local function graph_for(context)
  if not context.bufnr then
    return nil
  end
  return graph_builder.build(context.bufnr)
end

---Shared suggestion shape for graph-derived findings.
local function finding(rule, fn, opts)
  return {
    rule = rule,
    title = opts.title,
    category = opts.category,
    severity = opts.severity or "info",
    confidence = opts.confidence or 0.6,
    lnum = opts.lnum or fn.start_lnum,
    text = fn.name,
    reason = opts.reason,
  }
end

-- R010: function length, measured from the real range ------------------
function M.long_function(context)
  local graph = graph_for(context)
  if not graph then
    return {}
  end

  local limit = config.get().structural.max_function_lines
  local out = {}

  for _, fn in ipairs(graph.functions) do
    if fn.line_count > limit then
      table.insert(
        out,
        finding("R010", fn, {
          title = string.format("Function is %d lines", fn.line_count),
          category = "style",
          confidence = 0.65,
          reason = string.format(
            "%s spans lines %d-%d; the limit is %d. Consider extracting part of it.",
            fn.name,
            fn.start_lnum,
            fn.end_lnum,
            limit
          ),
        })
      )
    end
  end
  return out
end

-- R011: parameter count ------------------------------------------------
function M.too_many_params(context)
  local graph = graph_for(context)
  if not graph then
    return {}
  end

  local limit = config.get().structural.max_params
  local out = {}

  for _, fn in ipairs(graph.functions) do
    if fn.params > limit then
      table.insert(
        out,
        finding("R011", fn, {
          title = string.format("%d parameters", fn.params),
          category = "style",
          confidence = 0.7,
          reason = string.format(
            "%s takes %d parameters (limit %d). Consider grouping them into an object or struct.",
            fn.name,
            fn.params,
            limit
          ),
        })
      )
    end
  end
  return out
end

-- R012: nesting depth ---------------------------------------------------
function M.deep_nesting(context)
  local graph = graph_for(context)
  if not graph then
    return {}
  end

  local limit = config.get().structural.max_depth
  local out = {}

  for _, fn in ipairs(graph.functions) do
    if fn.max_depth > limit then
      table.insert(
        out,
        finding("R012", fn, {
          title = string.format("Nested %d levels deep", fn.max_depth),
          category = "style",
          confidence = 0.6,
          reason = string.format(
            "%s nests %d levels (limit %d). Early returns or a guard clause usually flatten this.",
            fn.name,
            fn.max_depth,
            limit
          ),
        })
      )
    end
  end
  return out
end

-- R013: nested loops (performance) --------------------------------------
function M.nested_loops(context)
  local graph = graph_for(context)
  if not graph then
    return {}
  end

  local out = {}
  for _, fn in ipairs(graph.functions) do
    for _, lnum in ipairs(fn.nested_loops) do
      table.insert(
        out,
        finding("R013", fn, {
          title = "Nested loop - quadratic cost",
          category = "performance",
          severity = "warning",
          confidence = 0.6,
          lnum = lnum,
          reason = string.format(
            "A loop inside a loop in %s runs len(outer) x len(inner) times. If both iterate the same data, a set or dictionary lookup is usually linear instead.",
            fn.name
          ),
        })
      )
    end
  end
  return out
end

-- R014: likely loop-invariant work (performance) -------------------------
--
-- Two lists, because a bare method name is a terrible signal. `counts.get(k)`
-- is a dictionary lookup, not an HTTP request - matching bare `get` produced
-- exactly that false positive on the eval corpus.

-- Unambiguous: these are expensive whatever the receiver.
local EXPENSIVE_BARE = {
  readFileSync = true,
  writeFileSync = true,
  urlopen = true,
  connect = true,
  compile = true,
}

-- Ambiguous method names that only matter on a known receiver.
local EXPENSIVE_QUALIFIED = {
  ["requests.get"] = true,
  ["requests.post"] = true,
  ["axios.get"] = true,
  ["axios.post"] = true,
  ["http.get"] = true,
  ["session.get"] = true,
  ["session.post"] = true,
  ["cursor.execute"] = true,
  ["db.query"] = true,
  ["json.loads"] = true,
  ["json.dumps"] = true,
  ["JSON.parse"] = true,
  ["JSON.stringify"] = true,
  ["subprocess.run"] = true,
  ["subprocess.call"] = true,
}

---@param name string full call text, e.g. "counts.get" or "readFileSync"
---@return string|nil the label to report, or nil when it is not expensive
local function expensive_call(name)
  if EXPENSIVE_QUALIFIED[name] then
    return name
  end
  local bare = name:match("([%w_]+)$") or name
  if EXPENSIVE_BARE[bare] then
    return bare
  end
  return nil
end

function M.loop_invariant_work(context)
  local graph = graph_for(context)
  if not graph then
    return {}
  end

  local out = {}
  local seen = {}

  for _, fn in ipairs(graph.functions) do
    for _, call in ipairs(fn.calls_in_loop) do
      local label = expensive_call(call.name)
      local key = call.lnum .. ":" .. tostring(label)
      if label and not seen[key] then
        seen[key] = true
        table.insert(
          out,
          finding("R014", fn, {
            title = string.format("%s() called inside a loop", label),
            category = "performance",
            severity = "warning",
            confidence = 0.55,
            lnum = call.lnum,
            reason = string.format(
              "%s() is expensive and is being called on every iteration of a loop in %s. If the result does not depend on the loop variable, hoist it out.",
              label,
              fn.name
            ),
          })
        )
      end
    end
  end
  return out
end

-- R018: the file does not parse ------------------------------------------
--
-- Reported on a real file: a stray `hello = ` made the file invalid Python,
-- and the panel said nothing at all. Every structural rule downstream is
-- working from a damaged tree at that point, so the honest thing is to say
-- where it broke rather than report confidently on guesswork.
function M.parse_error(context)
  local graph = graph_for(context)
  if not graph or not graph.parse_error_lnum then
    return {}
  end

  return {
    {
      rule = "R018",
      title = "File does not parse",
      category = "best_practices",
      severity = "warning",
      confidence = 0.95,
      lnum = graph.parse_error_lnum,
      text = "",
      reason = "The parser could not read this file from here. Structural findings below this point are unreliable, and completions have less to work with.",
    },
  }
end

-- R019: a parameter the function never uses -------------------------------
function M.unused_parameter(context)
  local graph = graph_for(context)
  if not graph or not graph.accurate then
    return {}
  end

  local out = {}
  for _, fn in ipairs(graph.functions) do
    if fn.param_names and fn.used_identifiers then
      for index, name in ipairs(fn.param_names) do
        -- `self` and `cls` are conventions, not arguments. A leading
        -- underscore is the established way to say "deliberately unused".
        local conventional = name == "self" or name == "cls" or name:match("^_")
        -- The first parameter of a method is the receiver.
        local receiver = fn.method and index == 1
        if not conventional and not receiver and name ~= "" and not fn.used_identifiers[name] then
          table.insert(
            out,
            finding("R019", fn, {
              title = string.format("Parameter `%s` is never used", name),
              category = "best_practices",
              severity = "info",
              confidence = 0.7,
              reason = string.format(
                "%s takes `%s` but never mentions it. Either it is dead weight, or the body is not finished.",
                fn.name,
                name
              ),
            })
          )
        end
      end
    end
  end
  return out
end

-- R017: a method nested inside another method ----------------------------
--
-- `def forward(self, x)` indented one level too far ends up inside
-- `__init__`, where it is defined on every construction and reachable from
-- nowhere. Python accepts it silently. Found on a real file where it was the
-- actual bug and nothing reported it.
function M.nested_method(context)
  local graph = graph_for(context)
  if not graph or not graph.accurate then
    return {}
  end

  local out = {}
  for _, fn in ipairs(graph.functions) do
    if fn.nested_in_function and fn.first_param == "self" then
      table.insert(
        out,
        finding("R017", fn, {
          title = "Method defined inside another method",
          category = "best_practices",
          severity = "warning",
          confidence = 0.8,
          reason = string.format(
            "%s takes `self` but is defined inside another function, so it is re-created on every call and is not a method of the class. Usually one indent level too far.",
            fn.name
          ),
        })
      )
    end
  end
  return out
end

-- R015: local function never called in this file -------------------------
function M.unused_local_function(context)
  local graph = graph_for(context)
  -- Needs real call edges: the heuristic backend misses calls through
  -- aliases and comprehensions, so a false "never called" is likely.
  if not graph or not graph.accurate then
    return {}
  end

  local out = {}
  for _, fn in ipairs(graph.functions) do
    -- Report only when the graph can show the function is file-private.
    -- `private == nil` means "cannot tell" - for example a JavaScript function
    -- that may be re-exported via module.exports - and silence is the right
    -- answer there. Guessing produced false positives on exported functions.
    local anonymous = fn.name:match("^<anonymous")
    local public_api = fn.name:match("[%.:]")

    -- A dunder is called by the language, not by your code: __init__ with no
    -- callers in the file is a constructor, not dead code. Reported on a real
    -- file and it was the only thing the tool had to say about it.
    local dunder = fn.name:match("^__.*__$")

    -- A method's callers are obj.method(), which this graph does not resolve,
    -- so "nothing calls it here" is not evidence of anything.
    local method = fn.method == true

    if fn.private == true and not anonymous and not public_api and not dunder and not method and #fn.called_by == 0 then
      table.insert(
        out,
        finding("R015", fn, {
          title = "Not called anywhere in this file",
          category = "best_practices",
          confidence = 0.5,
          reason = string.format(
            "%s is defined but never called here. That is expected for exported or entry-point functions; otherwise it may be dead code.",
            fn.name
          ),
        })
      )
    end
  end
  return out
end

-- R016: cyclomatic complexity --------------------------------------------
function M.complexity(context)
  local graph = graph_for(context)
  if not graph then
    return {}
  end

  local limit = config.get().structural.max_complexity
  local out = {}

  for _, fn in ipairs(graph.functions) do
    -- Branches plus one, the standard formulation.
    local score = fn.branches + 1
    if score > limit then
      table.insert(
        out,
        finding("R016", fn, {
          title = string.format("Cyclomatic complexity %d", score),
          category = "style",
          confidence = 0.6,
          reason = string.format(
            "%s has %d independent paths (limit %d), which is the number of tests needed to cover it.",
            fn.name,
            score,
            limit
          ),
        })
      )
    end
  end
  return out
end

M.all = {
  { id = "R010", run = M.long_function },
  { id = "R011", run = M.too_many_params },
  { id = "R012", run = M.deep_nesting },
  { id = "R013", run = M.nested_loops },
  { id = "R014", run = M.loop_invariant_work },
  { id = "R015", run = M.unused_local_function },
  { id = "R016", run = M.complexity },
  { id = "R017", run = M.nested_method },
  { id = "R018", run = M.parse_error },
  { id = "R019", run = M.unused_parameter },
}

return M
