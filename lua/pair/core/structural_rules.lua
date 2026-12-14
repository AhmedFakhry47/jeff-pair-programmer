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
              bare,
              fn.name
            ),
          })
        )
      end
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
    -- Only flag things that look private to this file. A dotted or colon name
    -- (M.process, exports.handler, Class:method) is almost always public API,
    -- and cross-file callers are invisible from here - flagging those produced
    -- exactly the kind of noise that makes people disable a linter.
    local public_api = fn.name:match("[%.:]")
    local anonymous = fn.name:match("^<anonymous")
    local private_by_convention = graph.language ~= "python" or fn.name:match("^_")

    if not anonymous and not public_api and private_by_convention and #fn.called_by == 0 then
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
}

return M
