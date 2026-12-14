-- Local model provider (ISS-015).
--
-- Asks a locally-running code model for a fill-in-middle completion at the
-- cursor. Opt-in, localhost-only by default, and fully asynchronous.
--
-- Two findings from benchmarking qwen2.5-coder:3b on an M4 are load-bearing:
--   * cold load is ~16s, warm is ~190ms -> the model must be pre-warmed
--   * without `raw = true` ollama applies a chat template and returns prose
--     instead of code -> `raw` is mandatory, and tested for

local config = require("pair.config")
local prompt_builder = require("pair.core.prompt")

local M = {}

M.name = "local_llm"
M.synchronous = false

M._inflight = nil
M._warmed = false
M._unavailable_reported = false
M._cancelled = false
-- Set once the model has answered, i.e. it is resident. Until then requests get
-- the cold deadline rather than the warm one.
M._ready = false

---Injection point for tests: replaced with a stub so the suite needs no HTTP
---server and no model. Signature: (url, body, opts, callback).
---@type fun(url: string, body: table, opts: table, callback: fun(err: string|nil, decoded: table|nil))
M.request = nil

---@return boolean ok
---@return string|nil err
local function endpoint_allowed(endpoint)
  local cfg = config.get().local_llm
  local host = endpoint:match("^https?://([^:/]+)")
  if not host then
    return false, "endpoint is not a valid URL: " .. tostring(endpoint)
  end
  local is_local = host == "localhost" or host == "127.0.0.1" or host == "::1" or host == "0.0.0.0"
  if not is_local and not cfg.allow_remote then
    return false,
      string.format(
        "refusing to send buffer content to non-local host '%s'. Set local_llm.allow_remote = true to override (unsupported).",
        host
      )
  end
  return true, nil
end

---Default transport: curl via vim.system, so nothing blocks the editor.
---@param url string
---@param body table
---@param opts table
---@param callback fun(err: string|nil, decoded: table|nil)
local function curl_request(url, body, opts, callback)
  local encoded = vim.json.encode(body)
  local timeout_s = math.max(1, math.ceil((opts.timeout_ms or 1000) / 1000))

  local cmd = {
    "curl",
    "--silent",
    "--show-error",
    "--max-time",
    tostring(timeout_s),
    "--header",
    "Content-Type: application/json",
    "--data-binary",
    "@-",
    url,
  }

  local ok, handle = pcall(vim.system, cmd, { stdin = encoded, text = true }, function(result)
    if result.code ~= 0 then
      callback(string.format("curl exited %d: %s", result.code, (result.stderr or ""):gsub("%s+$", "")), nil)
      return
    end
    local decoded_ok, decoded = pcall(vim.json.decode, result.stdout or "")
    if not decoded_ok then
      callback("malformed JSON from model endpoint", nil)
      return
    end
    callback(nil, decoded)
  end)

  if not ok then
    callback("could not spawn curl: " .. tostring(handle), nil)
    return nil
  end

  return handle
end

---@return fun(url, body, opts, callback)
local function transport()
  return M.request or curl_request
end

---Keep the model resident so the first real suggestion is not a 16s stall.
function M.prewarm()
  local cfg = config.get().local_llm
  if not cfg.enabled or M._warmed then
    return
  end
  M._warmed = true

  local allowed = endpoint_allowed(cfg.endpoint)
  if not allowed then
    return
  end

  transport()(cfg.endpoint .. "/api/generate", {
    model = cfg.model,
    prompt = "",
    stream = false,
    raw = true,
    keep_alive = cfg.keep_alive,
    options = { num_predict = 1 },
  }, { timeout_ms = cfg.cold_timeout_ms + 10000 }, function(err)
    if not err then
      M._ready = true
    end
  end)
end

---Deadline for the next request: generous while the model may still be
---loading, tight once it has proven it is resident.
---@return integer
function M.current_timeout()
  local cfg = config.get().local_llm
  return M._ready and cfg.timeout_ms or cfg.cold_timeout_ms
end

---The generator must not kill this provider before its own deadline, plus a
---small grace period for process teardown.
---@return integer
function M.get_timeout()
  return M.current_timeout() + 250
end

---@param context table
---@return boolean
function M.supports(context)
  local cfg = config.get().local_llm
  if not cfg.enabled then
    return false
  end
  -- Needs a cursor window to build a prompt from.
  return context.window ~= nil and #context.window.lines > 0
end

---Turn a raw completion into a suggestion with an applyable fix.
---@param completion string
---@param context table
---@return table[]
function M.to_suggestions(completion, context)
  completion = (completion or ""):gsub("%s+$", "")
  if completion == "" then
    return {}
  end

  local lines = vim.split(completion, "\n", { plain = true })
  local window = context.window
  local cfg = config.get().local_llm

  -- FIM models routinely continue past the insertion point, so most
  -- completions are multi-line. Offering only single-line output as applyable
  -- would make `accept` useless for almost every model suggestion - the exact
  -- problem ISS-013 fixed for rules. Apply the first line (the inline
  -- completion) and say how much more was proposed.
  local first = lines[1] or ""
  local applyable = first:gsub("%s+$", "") ~= ""

  local reason
  if #lines > 1 then
    reason = string.format("%s proposed %d lines; applying inserts the first", cfg.model, #lines)
  else
    reason = string.format("%s proposed a completion at the cursor", cfg.model)
  end

  return {
    {
      rule = "LLM",
      provider = M.name,
      model = cfg.model,
      title = "Complete: " .. first:gsub("^%s+", ""),
      category = "completion",
      severity = "hint",
      -- Not a calibrated probability. Documented as such; ISS-018 replaces it
      -- with a learned acceptance score.
      confidence = cfg.assumed_confidence,
      lnum = window.cursor_lnum,
      text = first,
      reason = reason,
      continuation = #lines > 1 and vim.list_slice(lines, 2, #lines) or nil,
      fix = applyable and {
        kind = "insert",
        start_lnum = window.cursor_lnum,
        start_col = window.cursor_col,
        end_lnum = window.cursor_lnum,
        end_col = window.cursor_col,
        replacement = { first },
      } or nil,
    },
  }
end

---@param context table
---@param callback fun(err: string|nil, suggestions: table[]|nil)
function M.generate(context, callback)
  local cfg = config.get().local_llm

  local allowed, err = endpoint_allowed(cfg.endpoint)
  if not allowed then
    callback(err, nil)
    return
  end

  -- Too little context produces confident nonsense; say nothing instead.
  if prompt_builder.context_size(context) < cfg.min_context_chars then
    callback(nil, {})
    return
  end

  local built = prompt_builder.build(context, {
    model = cfg.model,
    max_tokens = cfg.max_prompt_tokens,
    language = context.metadata and context.metadata.language,
  })

  if built.prompt == "" then
    callback(nil, {})
    return
  end

  M._cancelled = false
  M._inflight = transport()(cfg.endpoint .. "/api/generate", {
    model = cfg.model,
    prompt = built.prompt,
    stream = false,
    -- MANDATORY: without this ollama applies a chat template and returns an
    -- explanation in prose rather than code. Asserted by a test.
    raw = true,
    keep_alive = cfg.keep_alive,
    options = {
      num_predict = cfg.max_tokens,
      temperature = cfg.temperature,
      stop = cfg.stop,
    },
  }, { timeout_ms = M.current_timeout() }, function(req_err, decoded)
    M._inflight = nil

    if req_err then
      -- A request we killed ourselves is not a failure worth reporting.
      if M._cancelled then
        callback("cancelled", nil)
        return
      end
      -- A missing daemon is the normal case for most users; report once.
      if not M._unavailable_reported then
        M._unavailable_reported = true
        vim.schedule(function()
          vim.notify(
            "pair.nvim: local model unavailable (" .. req_err .. "). See :checkhealth pair",
            vim.log.levels.WARN
          )
        end)
      end
      callback(req_err, nil)
      return
    end

    -- The model answered, so it is resident: later requests use the tight
    -- warm deadline.
    M._ready = true
    callback(nil, M.to_suggestions(decoded and decoded.response, context))
  end)
end

function M.cancel()
  local handle = M._inflight
  M._cancelled = true
  M._inflight = nil
  if handle and handle.kill then
    pcall(handle.kill, handle, "sigterm")
  end
end

---Probe for `:checkhealth pair`.
---@return boolean reachable
---@return string detail
function M.probe()
  local cfg = config.get().local_llm
  local ok = os.execute(string.format("curl --silent --max-time 2 %s/api/version > /dev/null 2>&1", cfg.endpoint))
  -- os.execute returns true/0 depending on Lua version.
  local reachable = ok == true or ok == 0
  return reachable, reachable and (cfg.endpoint .. " reachable") or (cfg.endpoint .. " not reachable")
end

return M
