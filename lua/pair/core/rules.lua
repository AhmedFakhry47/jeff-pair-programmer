-- Analysis rules.
--
-- Each rule is a pure function of the captured context, returning a list of
-- suggestion tables. Keeping them free of `vim.*` calls makes them trivially
-- unit-testable and safe to run on a background-ish path.
--
-- Suggestion shape:
--   { rule, title, category, severity, confidence, lnum (1-indexed), text,
--     reason, code (optional replacement snippet) }

local M = {}

---@alias pair.Suggestion table

---Trim surrounding whitespace. Local so rules stay independent of `vim.*`.
---@param s string
---@return string
local function trim(s)
  return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

---Comment markers per language family.
local LINE_COMMENT = {
  lua = "--",
  python = "#",
  ruby = "#",
}

---Strip a trailing comment so code patterns are not matched against prose.
---Quote-aware so a marker inside a string literal is not mistaken for a
---comment; it does not attempt block comments, which is an acceptable limit
---for line-oriented rules.
---@param line string
---@param lang string
---@return string
local function code_part(line, lang)
  local marker = LINE_COMMENT[lang] or "//"
  local quote, i = nil, 1

  while i <= #line do
    local ch = line:sub(i, i)

    if quote then
      if ch == "\\" then
        i = i + 1 -- skip the escaped character
      elseif ch == quote then
        quote = nil
      end
    elseif ch == '"' or ch == "'" or ch == "`" then
      quote = ch
    elseif line:sub(i, i + #marker - 1) == marker then
      return line:sub(1, i - 1)
    end

    i = i + 1
  end

  return line
end

local function is_comment(line, lang)
  local trimmed = line:match("^%s*(.-)%s*$")
  if lang == "lua" then
    return trimmed:sub(1, 2) == "--"
  elseif lang == "python" or lang == "ruby" then
    return trimmed:sub(1, 1) == "#"
  end
  return trimmed:sub(1, 2) == "//" or trimmed:sub(1, 1) == "*"
end

-- R001: debug statements left in source -------------------------------
local DEBUG_PATTERNS = {
  javascript = { "console%.log%s*%(", "debugger%s*;?" },
  javascriptreact = { "console%.log%s*%(", "debugger%s*;?" },
  typescript = { "console%.log%s*%(", "debugger%s*;?" },
  typescriptreact = { "console%.log%s*%(", "debugger%s*;?" },
  python = { "^%s*print%s*%(", "breakpoint%s*%(" },
  lua = { "^%s*print%s*%(" },
  go = { "fmt%.Println%s*%(" },
  ruby = { "^%s*puts%s" },
}

function M.debug_statements(context)
  local lang = context.metadata.language
  local patterns = DEBUG_PATTERNS[lang]
  if not patterns then
    return {}
  end

  local out = {}
  for i, raw in ipairs(context.buffer.lines) do
    local line = code_part(raw, lang)
    if not is_comment(raw, lang) then
      for _, pattern in ipairs(patterns) do
        if line:find(pattern) then
          table.insert(out, {
            rule = "R001",
            title = "Debug statement left in source",
            category = "best_practices",
            severity = "warning",
            confidence = 0.9,
            lnum = i,
            text = trim(raw),
            reason = "Debug output tends to leak into commits and production logs.",
            -- Deleting the whole line is the unambiguous fix. Expressed as a
            -- range from the start of this line to the start of the next, so
            -- the newline goes with it.
            fix = {
              kind = "delete_line",
              start_lnum = i,
              start_col = 0,
              end_lnum = i + 1,
              end_col = 0,
              replacement = {},
            },
          })
          break
        end
      end
    end
  end
  return out
end

-- R002: unowned TODO/FIXME --------------------------------------------
function M.unowned_todo(context)
  local out = {}
  for i, line in ipairs(context.buffer.lines) do
    local keyword = line:match("(TODO)") or line:match("(FIXME)") or line:match("(XXX)")
    if keyword then
      -- Owned markers look like TODO(jeff): ... or FIXME(#123):
      local owned = line:match(keyword .. "%s*%([^%)]+%)")
      if not owned then
        table.insert(out, {
          rule = "R002",
          title = string.format("%s without an owner", keyword),
          category = "best_practices",
          severity = "info",
          confidence = 0.65,
          lnum = i,
          text = trim(line),
          reason = string.format("Add an owner or issue id: %s(name): ...", keyword),
        })
      end
    end
  end
  return out
end

-- R003: long functions -------------------------------------------------
local FUNC_START = {
  lua = "^%s*[%w_%.:]*%s*function%s",
  javascript = "^%s*[%w_%s%.]*function%s",
  typescript = "^%s*[%w_%s%.]*function%s",
  python = "^%s*def%s",
  go = "^%s*func%s",
  ruby = "^%s*def%s",
}

local MAX_FUNCTION_LINES = 60

function M.long_functions(context)
  local lang = context.metadata.language
  local pattern = FUNC_START[lang]
  if not pattern then
    return {}
  end

  local out = {}
  local start_line, start_text = nil, nil

  local function close(at)
    if start_line and (at - start_line) > MAX_FUNCTION_LINES then
      table.insert(out, {
        rule = "R003",
        title = "Function is long",
        category = "style",
        severity = "info",
        confidence = 0.6,
        lnum = start_line,
        text = start_text,
        reason = string.format("%d lines (> %d). Consider extracting helpers.", at - start_line, MAX_FUNCTION_LINES),
      })
    end
  end

  for i, line in ipairs(context.buffer.lines) do
    if line:find(pattern) and not is_comment(line, lang) then
      close(i)
      start_line = i
      start_text = trim(line)
    end
  end
  close(#context.buffer.lines + 1)

  return out
end

-- R004: loose equality in JS/TS ---------------------------------------
---Locate a loose equality operator and return its 0-indexed column.
---Returns nil when the line contains only strict operators.
---@param line string
---@return integer|nil col0
---@return string|nil op  "==" or "!="
local function find_loose_operator(line)
  local init = 1
  while true do
    local s_idx, e_idx = line:find("[=!]=", init)
    if not s_idx then
      return nil, nil
    end

    local before = s_idx > 1 and line:sub(s_idx - 1, s_idx - 1) or ""
    local after = line:sub(e_idx + 1, e_idx + 1)
    local op = line:sub(s_idx, e_idx)

    -- Reject when part of ===, !==, <=, >= or =~.
    local part_of_strict = after == "=" or before == "=" or before == "<" or before == ">" or before == "!"
    if not part_of_strict then
      return s_idx - 1, op
    end

    init = e_idx + 1
  end
end

function M.loose_equality(context)
  local lang = context.metadata.language
  if not lang:match("^javascript") and not lang:match("^typescript") then
    return {}
  end

  local out = {}
  for i, raw in ipairs(context.buffer.lines) do
    local line = code_part(raw, lang)
    if not is_comment(raw, lang) then
      local col0, op = find_loose_operator(line)
      if col0 then
        table.insert(out, {
          rule = "R004",
          title = "Loose equality comparison",
          category = "best_practices",
          severity = "warning",
          confidence = 0.7,
          lnum = i,
          text = trim(raw),
          reason = "Prefer === / !== to avoid type coercion surprises.",
          fix = {
            kind = "replace",
            start_lnum = i,
            start_col = col0,
            end_lnum = i,
            end_col = col0 + 2,
            replacement = { op == "==" and "===" or "!==" },
          },
        })
      end
    end
  end
  return out
end

-- R005: risky dynamic evaluation ---------------------------------------
local EVAL_PATTERNS = {
  "%f[%w]eval%s*%(",
  "new%s+Function%s*%(",
  "child_process%.exec%s*%(",
  "os%.execute%s*%(",
  "subprocess%.call%s*%(.*shell%s*=%s*True",
}

function M.risky_eval(context)
  local out = {}
  local lang = context.metadata.language
  for i, raw in ipairs(context.buffer.lines) do
    local line = code_part(raw, lang)
    if not is_comment(raw, lang) then
      for _, pattern in ipairs(EVAL_PATTERNS) do
        if line:find(pattern) then
          table.insert(out, {
            rule = "R005",
            title = "Dynamic code execution",
            category = "security",
            severity = "error",
            confidence = 0.8,
            lnum = i,
            text = trim(raw),
            reason = "Dynamic evaluation of input is a common injection vector.",
          })
          break
        end
      end
    end
  end
  return out
end

-- Registry -------------------------------------------------------------
M.all = {
  { id = "R001", run = M.debug_statements },
  { id = "R002", run = M.unowned_todo },
  { id = "R003", run = M.long_functions },
  { id = "R004", run = M.loose_equality },
  { id = "R005", run = M.risky_eval },
}

return M
