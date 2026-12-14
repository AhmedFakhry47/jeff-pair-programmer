local Cache = {}

-- TODO(#42): add an eviction policy
function Cache.new(max_entries)
  return setmetatable({ entries = {}, max = max_entries or 100 }, { __index = Cache })
end

function Cache:get(key)
  local hit = self.entries[key]
  if hit == nil then
    return nil
  end
  return hit.value
end

function Cache:set(key, value)
  print("caching " .. key)
  self.entries[key] = { value = value, at = os.time() }
end

function Cache:load_plugin(name)
  -- intentionally dynamic
  os.execute("luarocks install " .. name)
end

return Cache
