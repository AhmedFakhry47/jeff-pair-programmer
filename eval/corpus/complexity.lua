-- Deep nesting and high branch count, with a clean function alongside.
local M = {}

function M.classify(value, mode, limit)
  if mode == "strict" then
    for i = 1, limit do
      if value > i then
        while value > 0 do
          if value % 2 == 0 then
            value = value - 1
          elseif value % 3 == 0 then
            value = value - 2
          else
            value = value - 3
          end
        end
      end
    end
  elseif mode == "loose" then
    if value then
      return "loose"
    elseif limit then
      return "limited"
    else
      return "none"
    end
  elseif mode == "exact" then
    if value == limit then
      return "exact"
    else
      return "inexact"
    end
  end
  return value
end

function M.simple(a)
  return a + 1
end

return M
