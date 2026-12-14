-- Prompt construction (ISS-016).
--
-- Builds a fill-in-middle prompt from a captured context, under a token budget.
-- Pure: no `vim.*` calls, no I/O - so it is unit-testable and cheap to reason
-- about.

local M = {}

-- Fill-in-middle control tokens. Qwen2.5-Coder and StarCoder2 share this
-- scheme; other families differ, hence the table.
M.templates = {
  qwen = {
    prefix = "<|fim_prefix|>",
    suffix = "<|fim_suffix|>",
    middle = "<|fim_middle|>",
  },
  starcoder = {
    prefix = "<fim_prefix>",
    suffix = "<fim_suffix>",
    middle = "<fim_middle>",
  },
  codellama = {
    prefix = "<PRE> ",
    suffix = " <SUF>",
    middle = " <MID>",
  },
}

---Pick a template from a model name.
---@param model string
---@return table template
---@return string family
function M.template_for(model)
  model = (model or ""):lower()
  if model:match("starcoder") or model:match("deepseek") then
    return M.templates.starcoder, "starcoder"
  elseif model:match("codellama") then
    return M.templates.codellama, "codellama"
  end
  return M.templates.qwen, "qwen"
end

---Rough token count. Deliberately an estimate: a real tokenizer would mean
---shipping vocabularies per model for no practical gain. ~3.6 chars/token is a
---reasonable average for code; round conservatively so we under-fill rather
---than overflow the context window.
---@param text string
---@return integer
function M.estimate_tokens(text)
  if not text or text == "" then
    return 0
  end
  return math.ceil(#text / 3.5)
end

---Trim a list of lines from the *front* until it fits a token budget.
---@param lines string[]
---@param budget integer
---@return string[]
local function trim_front(lines, budget)
  local out = vim.deepcopy and vim.deepcopy(lines) or { unpack(lines) }
  while #out > 0 and M.estimate_tokens(table.concat(out, "\n")) > budget do
    table.remove(out, 1)
  end
  return out
end

---Trim a list of lines from the *back* until it fits a token budget.
---@param lines string[]
---@param budget integer
---@return string[]
local function trim_back(lines, budget)
  local out = vim.deepcopy and vim.deepcopy(lines) or { unpack(lines) }
  while #out > 0 and M.estimate_tokens(table.concat(out, "\n")) > budget do
    table.remove(out)
  end
  return out
end

---Split the captured window into the text before and after the cursor.
---@param window table
---@return string prefix
---@return string suffix
function M.split_at_cursor(window)
  local before, after = {}, {}
  local cursor_index = window.cursor_lnum - window.start_lnum + 1

  for i, line in ipairs(window.lines) do
    if i < cursor_index then
      table.insert(before, line)
    elseif i > cursor_index then
      table.insert(after, line)
    else
      -- The cursor line itself is split mid-line.
      local col = math.min(window.cursor_col, #line)
      table.insert(before, line:sub(1, col))
      table.insert(after, line:sub(col + 1))
    end
  end

  return table.concat(before, "\n"), table.concat(after, "\n")
end

---Comment syntax per language, used to anchor the prompt's language.
local COMMENT = {
  python = "#",
  ruby = "#",
  lua = "--",
  javascript = "//",
  javascriptreact = "//",
  typescript = "//",
  typescriptreact = "//",
  go = "//",
  rust = "//",
  java = "//",
}

---Non-whitespace character count, used to decide whether there is enough
---context to be worth asking a model about.
---@param context table
---@return integer
function M.context_size(context)
  local window = context.window
  if not window then
    return 0
  end
  local joined = table.concat(window.lines or {}, "")
  return #(joined:gsub("%s", ""))
end

---Build a FIM prompt for a context.
---@param context table
---@param opts table {model: string, max_tokens: integer, language: string}
---@return table { prompt, prefix, suffix, tokens, family, truncated }
function M.build(context, opts)
  opts = opts or {}
  local budget = opts.max_tokens or 1024
  local template, family = M.template_for(opts.model)

  local window = context.window
  if not window or #window.lines == 0 then
    return { prompt = "", prefix = "", suffix = "", tokens = 0, family = family, truncated = false }
  end

  -- Reserve a little for the control tokens themselves.
  local control_cost = M.estimate_tokens(template.prefix .. template.suffix .. template.middle)
  local usable = math.max(0, budget - control_cost)

  -- Favour the prefix: what comes *before* the cursor matters more for a
  -- completion than what comes after.
  local prefix_budget = math.floor(usable * 0.65)
  local suffix_budget = usable - prefix_budget

  local prefix, suffix = M.split_at_cursor(window)
  local truncated = false

  -- FIM prompts carry no language signal, so a sparse buffer invites the model
  -- to guess - and it guesses whatever is most common on the internet. One
  -- comment line is cheap and keeps it in the right language.
  local language = opts.language or (context.metadata and context.metadata.language)
  local comment = language and COMMENT[language]
  if comment then
    local header = string.format("%s %s", comment, language)

    -- Bounded: the graph summary must not crowd out the code itself.
    if opts.graph and opts.graph ~= "" then
      local summary = opts.graph
      local cap = math.floor(budget * 0.15 * 3.5)
      if #summary > cap then
        summary = summary:sub(1, cap) .. "..."
      end
      header = header .. string.format("\n%s functions in this file: %s", comment, summary)
    end

    prefix = header .. "\n" .. prefix
  end

  if M.estimate_tokens(prefix) > prefix_budget then
    prefix = table.concat(trim_front(vim.split(prefix, "\n", { plain = true }), prefix_budget), "\n")
    truncated = true
  end

  if M.estimate_tokens(suffix) > suffix_budget then
    suffix = table.concat(trim_back(vim.split(suffix, "\n", { plain = true }), suffix_budget), "\n")
    truncated = true
  end

  local prompt = template.prefix .. prefix .. template.suffix .. suffix .. template.middle

  return {
    prompt = prompt,
    prefix = prefix,
    suffix = suffix,
    tokens = M.estimate_tokens(prompt),
    family = family,
    truncated = truncated,
  }
end

return M
