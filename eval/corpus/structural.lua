-- Structural problems that no line-local rule can see.
local function unused_helper(a)
  return a + 1
end

local function used_helper(a)
  return a * 2
end

local M = {}

function M.process(items, opts, retries, timeout, logger, cache)
  local results = {}
  for _, item in ipairs(items) do
    for _, opt in ipairs(opts) do
      if item == opt then
        results[#results + 1] = used_helper(item)
      end
    end
  end
  return results
end

return M
