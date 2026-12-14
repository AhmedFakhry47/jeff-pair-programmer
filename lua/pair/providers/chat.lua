-- Chat provider (ISS-024).
--
-- Talks to /api/chat with a `messages` array. Deliberately separate from the
-- completion provider:
--   * /api/chat, not /api/generate
--   * `raw` is NOT set - chat *wants* the model's template applied
--   * streaming, because a multi-paragraph answer at ~50 tok/s would otherwise
--     look like a freeze
--
-- This is not a suggestion provider: it is not in `config.providers` and does
-- not implement the provider contract.

local config = require("pair.config")

local M = {}

M._inflight = nil

---Injection point for tests (url, body, opts, on_chunk, on_done).
---@type fun(url: string, body: table, opts: table, on_chunk: fun(text: string), on_done: fun(err: string|nil))|nil
M.request = nil

---Streaming transport: ollama emits newline-delimited JSON objects.
local function curl_stream(url, body, opts, on_chunk, on_done)
  local encoded = vim.json.encode(body)
  local timeout_s = math.max(1, math.ceil((opts.timeout_ms or 60000) / 1000))

  -- A chunk boundary can land mid-object, so buffer the tail until a newline.
  local pending = ""

  local function consume(data)
    if not data then
      return
    end
    pending = pending .. data

    while true do
      local newline = pending:find("\n")
      if not newline then
        break
      end
      local line = pending:sub(1, newline - 1)
      pending = pending:sub(newline + 1)

      if line ~= "" then
        local ok, decoded = pcall(vim.json.decode, line)
        if ok and decoded then
          local text = decoded.message and decoded.message.content
          if text and text ~= "" then
            on_chunk(text)
          end
        end
      end
    end
  end

  local ok, handle = pcall(vim.system, {
    "curl",
    "--silent",
    "--show-error",
    "--no-buffer", -- stream rather than waiting for the full body
    "--max-time",
    tostring(timeout_s),
    "--header",
    "Content-Type: application/json",
    "--data-binary",
    "@-",
    url,
  }, {
    stdin = encoded,
    text = true,
    stdout = function(_, data)
      if data then
        vim.schedule(function()
          consume(data)
        end)
      end
    end,
  }, function(result)
    vim.schedule(function()
      if result.code ~= 0 then
        on_done(string.format("curl exited %d: %s", result.code, (result.stderr or ""):gsub("%s+$", "")))
      else
        on_done(nil)
      end
    end)
  end)

  if not ok then
    on_done("could not spawn curl: " .. tostring(handle))
    return nil
  end

  return handle
end

---@return boolean ok
---@return string|nil err
function M.available()
  local cfg = config.get().local_llm
  if not cfg.enabled then
    return false,
      "the local model provider is disabled. Enable it with:\n"
        .. '  require("pair").setup({ providers = { "rules", "local_llm" },\n'
        .. "                          local_llm = { enabled = true } })"
  end

  local host = cfg.endpoint:match("^https?://([^:/]+)")
  local is_local = host == "localhost" or host == "127.0.0.1" or host == "::1" or host == "0.0.0.0"
  if not is_local and not cfg.allow_remote then
    return false, string.format("refusing to send buffer content to non-local host '%s'", host)
  end

  return true, nil
end

---Approximate token count, shared convention with the prompt builder.
---@param messages table[]
---@return integer
function M.estimate_tokens(messages)
  local total = 0
  for _, message in ipairs(messages) do
    total = total + math.ceil(#(message.content or "") / 3.5)
  end
  return total
end

---Drop the oldest turns until the history fits the budget. The system message
---(index 1) is always kept, since it carries the code context.
---@param messages table[]
---@param budget integer
---@return table[]
function M.trim_history(messages, budget)
  local out = vim.deepcopy(messages)
  while #out > 2 and M.estimate_tokens(out) > budget do
    -- Remove the oldest exchange after the system message.
    table.remove(out, 2)
  end
  return out
end

---Send a conversation and stream the reply.
---@param messages table[] {{role, content}, ...}
---@param on_chunk fun(text: string)
---@param on_done fun(err: string|nil)
function M.send(messages, on_chunk, on_done)
  local ok, err = M.available()
  if not ok then
    on_done(err)
    return
  end

  local cfg = config.get().local_llm
  local chat_cfg = config.get().chat

  local trimmed = M.trim_history(messages, chat_cfg.max_history_tokens)

  M._inflight = (M.request or curl_stream)(
    cfg.endpoint .. "/api/chat",
    {
      model = chat_cfg.model or cfg.model,
      messages = trimmed,
      stream = true,
      keep_alive = cfg.keep_alive,
      options = {
        temperature = chat_cfg.temperature,
        num_predict = chat_cfg.max_tokens,
      },
    },
    { timeout_ms = chat_cfg.timeout_ms },
    on_chunk,
    function(stream_err)
      M._inflight = nil
      on_done(stream_err)
    end
  )
end

function M.cancel()
  local handle = M._inflight
  M._inflight = nil
  if handle and handle.kill then
    pcall(handle.kill, handle, "sigterm")
    return true
  end
  return false
end

---@return boolean
function M.is_streaming()
  return M._inflight ~= nil
end

return M
