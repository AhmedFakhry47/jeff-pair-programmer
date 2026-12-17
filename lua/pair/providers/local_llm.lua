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
local indent = require("pair.core.indent")
local prompt_builder = require("pair.core.prompt")
local cache = require("pair.core.completion_cache")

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
    -- vim.system delivers on_exit in a fast event context, where much of the
    -- API is forbidden - nvim_get_option_value among it, which the re-indent
    -- needs. Hand back to the main loop before anyone touches the buffer.
    vim.schedule(function()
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
---loading, tight once it is resident - and scaled to the generation mode,
---since latency tracks tokens generated.
---@return integer
function M.current_timeout()
  local cfg = config.get().local_llm
  if not M._ready then
    return cfg.cold_timeout_ms
  end
  if cfg.multiline then
    return cfg.multiline_timeout_ms or cfg.timeout_ms
  end
  return cfg.timeout_ms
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

---Remove the partial word the model restated from the front of a completion.
---
---FIM models frequently repeat the identifier under the cursor: with "    r"
---typed, the answer comes back as "rows = load_rows(path)". Inserted verbatim
---that gives "    rrows = load_rows(path)".
---
---Only the identifier is trimmed. A general longest-overlap match would also
---eat leading whitespace and corrupt indentation in subtler ways.
---@param text string first line of the completion
---@param context table
---@return string
function M.trim_overlap(text, context)
  local window = context.window
  if not window or type(text) ~= "string" then
    return text
  end
  local line_text = (window.lines and window.lines[window.cursor_lnum - window.start_lnum + 1]) or ""
  local before = line_text:sub(1, window.cursor_col)
  local partial = before:match("[%w_]+$")
  if partial and text:sub(1, #partial) == partial then
    return text:sub(#partial + 1)
  end
  return text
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
  -- Drop trailing blanks from the generation stopping mid-stream.
  while #lines > 1 and not lines[#lines]:match("%S") do
    table.remove(lines)
  end

  -- Where this block will sit. Needed before truncation, because "has the
  -- model left the block?" is a question about the target indentation.
  local line_text = ""
  if window and window.lines then
    line_text = window.lines[window.cursor_lnum - window.start_lnum + 1] or ""
  end
  local before_cursor = line_text:sub(1, (window and window.cursor_col) or 0)
  local blank_before = before_cursor:match("^%s*$") ~= nil
  local cursor_indent = line_text:match("^(%s*)") or ""

  local insertion_indent
  if context.bufnr and vim.api.nvim_buf_is_valid(context.bufnr) and window then
    if blank_before and #before_cursor == 0 then
      insertion_indent = indent.for_blank_line(context.bufnr, window.cursor_lnum)
    elseif blank_before then
      insertion_indent = before_cursor
    else
      insertion_indent = cursor_indent or ""
    end
  else
    insertion_indent = cursor_indent or ""
  end

  -- Stop at the point the model leaves the block being written. Observed
  -- without this: completing inside a function body ran on past the function
  -- and appended `if __name__ == "__main__":`.
  --
  -- The test used to be the CURSOR line's indentation, which is empty when the
  -- cursor sits on a fresh blank line - so on exactly the common case the
  -- truncation was skipped. Worse than cosmetic: the stray column-0 line then
  -- became the minimum indent, and re-indenting against it pushed the entire
  -- block one level too deep, producing an IndentationError.
  local model_indents = false
  for _, line in ipairs(lines) do
    if line:match("%S") then
      model_indents = line:match("^%s") ~= nil
      break
    end
  end

  if cfg.multiline and #insertion_indent > 0 and model_indents then
    for i = 2, #lines do
      local line = lines[i]
      if line:match("%S") and not line:match("^%s") then
        for _ = i, #lines do
          table.remove(lines)
        end
        break
      end
    end
    while #lines > 1 and not lines[#lines]:match("%S") do
      table.remove(lines)
    end
  end

  if window then
    local trimmed = M.trim_overlap(lines[1] or "", context)
    if trimmed ~= lines[1] then
      lines[1] = trimmed
      if lines[1] == "" and #lines == 1 then
        return {}
      end
    end
  end

  local first = lines[1] or ""
  local multiline = cfg.multiline and #lines > 1
  -- Mid-word, a ten-line block is both too slow and not what was asked.
  if multiline and not cfg.multiline_while_typing and M.is_typing() then
    multiline = false
  end

  -- With the cursor at the end of a non-empty line, the model's first token is
  -- a newline, so lines[1] is blank. Judging applyability on lines[1] alone
  -- threw away ten usable lines and showed "Complete 10 lines: " with an empty
  -- title and no fix - a suggestion the user could see but not act on.
  --
  -- The blank line is kept, not stripped: it is what puts the block on the
  -- following line. Dropping it would weld the first statement onto the end of
  -- the cursor line.
  local applyable = false
  local display = first
  for index, line in ipairs(lines) do
    if line:gsub("%s+$", "") ~= "" then
      applyable = index == 1 or multiline
      display = line
      break
    end
  end

  -- Normalise to the buffer's indentation HERE, before the suggestion is
  -- built, so the panel preview and the inserted text are the same string.
  -- Re-indenting later, inside the apply path, made the two disagree - and
  -- reindent was in fact never called there at all.
  if context.bufnr and vim.api.nvim_buf_is_valid(context.bufnr) then
    local base = insertion_indent

    -- Continuation lines first: reindent anchors them to `base`, so `base`
    -- must already be correct or everything after line 1 is wrong.
    if multiline then
      -- At column 0 the model indents line 1 as well, so it can anchor the
      -- rest. Mid-line it cannot: the prefix supplied that indentation.
      lines = indent.reindent(lines, context.bufnr, base, blank_before and #before_cursor == 0)
      first = lines[1] or first
    end

    -- Only line 1 needs this. It is the text that lands AT the cursor, where
    -- the buffer may supply the indentation, none of it, or all of it already.
    -- Lines 2+ start on fresh lines and reindent has placed them against
    -- `base` - reaching into those strips indentation that was already right.
    --
    -- A blank line 1 means the model chose to start on the next line; there is
    -- nothing at the cursor to normalise.
    if lines[1] and lines[1]:gsub("%s+$", "") ~= "" then
      local stripped = lines[1]:gsub("^%s+", "")
      -- Prefix only when the buffer has nothing before the cursor to supply it.
      lines[1] = (blank_before and #before_cursor == 0) and (base .. stripped) or stripped
    end
    first = lines[1] or first
  end

  local reason
  if multiline then
    reason = string.format(
      "%s proposed %d lines, re-indented to this buffer; applying inserts them as shown",
      cfg.model,
      #lines
    )
  elseif #lines > 1 then
    reason = string.format("%s proposed %d lines; applying inserts the first", cfg.model, #lines)
  else
    reason = string.format("%s proposed a completion at the cursor", cfg.model)
  end

  return {
    {
      rule = "LLM",
      provider = M.name,
      model = cfg.model,
      title = (multiline and string.format("Complete %d lines: ", #lines) or "Complete: ") .. display:gsub("^%s+", ""),
      category = "completion",
      severity = "hint",
      -- Not a calibrated probability. Documented as such; ISS-018 replaces it
      -- with a learned acceptance score.
      confidence = cfg.assumed_confidence,
      lnum = window.cursor_lnum,
      text = display,
      reason = reason,
      continuation = #lines > 1 and vim.list_slice(lines, 2, #lines) or nil,
      fix = applyable and {
        kind = multiline and "insert_lines" or "insert",
        start_lnum = window.cursor_lnum,
        start_col = window.cursor_col,
        end_lnum = window.cursor_lnum,
        end_col = window.cursor_col,
        replacement = multiline and lines or { first },
      } or nil,
    },
  }
end

---The cursor line split at the cursor, with the line number, as a cache key.
---
---Stable under typing in a way the windowed prompt prefix is not: typing
---appends to `before` and leaves `after` alone.
---@param context table
---@return string before
---@return string after
function M.cursor_split(context)
  local window = context.window
  if not window then
    return "", ""
  end
  local line_text = (window.lines and window.lines[window.cursor_lnum - window.start_lnum + 1]) or ""
  local col = window.cursor_col or 0
  return string.format("%d:%s", window.cursor_lnum, line_text:sub(1, col)), line_text:sub(col + 1)
end

---Is the user mid-edit? Insert mode means a keystroke is probably next.
---@return boolean
function M.is_typing()
  return vim.fn.mode():sub(1, 1) == "i"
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

  -- A summary of the file's functions gives the model names it can call,
  -- rather than inventing a helper that does not exist (ISS-026).
  local graph_summary
  if cfg.include_graph and context.bufnr then
    local ok, g = pcall(require("pair.core.graph").build, context.bufnr)
    if ok then
      graph_summary = require("pair.core.graph").summarise(g)
    end
  end

  local built = prompt_builder.build(context, {
    model = cfg.model,
    max_tokens = cfg.max_prompt_tokens,
    language = context.metadata and context.metadata.language,
    graph = graph_summary,
  })

  if built.prompt == "" then
    callback(nil, {})
    return
  end

  -- Typing along with the model's own proposal is the common case while
  -- writing. Re-asking costs 26-71ms for an answer already in hand, and
  -- replaces the suggestion with an identical one, which flickers.
  local want_block = cfg.multiline and (cfg.multiline_while_typing or not M.is_typing())
  local mode = want_block and "multi" or "single"

  -- Key the cache on the cursor LINE, not on the built prompt. The prompt's
  -- prefix is a cursor-centred window: it shifts as the cursor moves, so two
  -- consecutive keystrokes do not look like an extension of one another and
  -- nothing ever matched. Measured: 0 hits in 10 keystrokes before this.
  local key_before, key_after = M.cursor_split(context)
  local reused = cache.reuse(context.bufnr, key_before, key_after, mode)
  if reused then
    callback(nil, M.to_suggestions(reused, context))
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
      num_predict = (cfg.multiline and (cfg.multiline_while_typing or not M.is_typing())) and cfg.multiline_max_tokens
        or cfg.max_tokens,
      temperature = cfg.temperature,
      -- A newline stop is what keeps single-line completions fast; multi-line
      -- mode must drop it or the model can never produce a second line.
      stop = (function()
        if not cfg.multiline or (not cfg.multiline_while_typing and M.is_typing()) then
          return cfg.stop
        end
        local out = {}
        for _, token in ipairs(cfg.stop) do
          if token ~= "\n" then
            table.insert(out, token)
          end
        end
        -- Tell the model where the block ends instead of generating past it
        -- and truncating afterwards. The post-hoc truncation stays as a
        -- safety net for models that ignore stops.
        local ends = cfg.block_end_stop or {}
        local lang = (context.file and context.file.filetype) or (context.metadata and context.metadata.language) or ""
        for _, token in ipairs(ends[lang] or ends._default or {}) do
          table.insert(out, token)
        end
        return out
      end)(),
    },
  }, { timeout_ms = M.current_timeout() }, function(req_err, decoded)
    M._inflight = nil

    if req_err then
      -- A request we killed ourselves is not a failure worth reporting.
      if M._cancelled then
        callback("cancelled", nil)
        return
      end
      -- Classify, so the message names a cause the user can act on and the
      -- agent does not print the raw curl text on top of it.
      local kind, message
      if req_err:match("exited 28") or req_err:match("timed out") then
        kind = "timeout"
        -- A warm deadline was used, but an idle daemon may have evicted the
        -- model once keep_alive expired - in which case this really was a cold
        -- start. Forget readiness so the next attempt gets the cold deadline
        -- rather than timing out again.
        M._ready = false
        message = string.format(
          "pair.nvim: the model did not answer in time. If it had been idle, the next request reloads it (~16s).%s",
          cfg.multiline
              and " Multi-line generation takes 1.8-2.3s; raise local_llm.multiline_timeout_ms if this repeats."
            or ""
        )
      elseif req_err:match("exited 7") or req_err:match("refused") or req_err:match("spawn") then
        kind = "unreachable"
        message =
          string.format("pair.nvim: cannot reach the model daemon at %s. Start it with `ollama serve`.", cfg.endpoint)
      else
        kind = "error"
        message = "pair.nvim: local model error: " .. req_err
      end

      if not M._unavailable_reported then
        M._unavailable_reported = true
        vim.schedule(function()
          vim.notify(message .. " See :checkhealth pair", vim.log.levels.WARN)
        end)
      end

      -- Hand back the classification rather than the raw text.
      callback(kind, nil)
      return
    end

    -- The model answered, so it is resident: later requests use the tight
    -- warm deadline.
    M._ready = true
    local completion = decoded and decoded.response
    -- Keyed to the exact prefix and suffix it answered, so typing along with
    -- it can be served without another request.
    -- Store the text as it will be shown: the user types along with THAT, so
    -- caching the raw response means the next keystroke never matches.
    local cacheable = completion
    if type(cacheable) == "string" then
      local head, rest = cacheable:match("^([^\n]*)(.*)$")
      cacheable = M.trim_overlap(head or "", context) .. (rest or "")
    end
    cache.store(context.bufnr, key_before, key_after, cacheable, mode)
    callback(nil, M.to_suggestions(completion, context))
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
