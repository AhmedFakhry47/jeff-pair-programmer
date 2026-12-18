-- Function graph (ISS-026).
--
-- Per-file structure that line-local rules cannot see: where each function
-- starts and ends, how many parameters it takes, how deeply it nests, what it
-- calls, and what calls it.
--
-- Two backends behind one interface:
--   * treesitter - accurate, used when a parser for the language exists
--   * heuristic  - braces for C-like languages, indentation for Python
--
-- The fallback exists because parsers are frequently absent: a stock Neovim
-- ships only c, lua, markdown, query, vim and vimdoc, so Python and JavaScript
-- need `:TSInstall`. Requiring a parser would mean doing nothing for most
-- users, so the graph degrades in accuracy rather than disappearing.

local M = {}

M._cache = {}

-- Node types that are a function, per grammar.
local FUNCTION_NODES = {
  python = { function_definition = true },
  lua = { function_declaration = true, function_definition = true },
  javascript = {
    function_declaration = true,
    method_definition = true,
    arrow_function = true,
    function_expression = true,
  },
  typescript = {
    function_declaration = true,
    method_definition = true,
    arrow_function = true,
    function_expression = true,
  },
  go = { function_declaration = true, method_declaration = true },
  rust = { function_item = true },
  java = { method_declaration = true, constructor_declaration = true },
  ruby = { method = true, singleton_method = true },
}

-- Node types that introduce a loop, used for the performance rules.
-- Loop *statements* only. Clause nodes such as Lua's for_generic_clause and
-- Go's range_clause are children of the statement, so counting both would
-- double the measured nesting depth.
local LOOP_NODES = {
  for_statement = true,
  while_statement = true,
  for_in_statement = true,
  for_of_statement = true,
  repeat_statement = true,
}

-- Node types that branch, for cyclomatic complexity. Grammars name these
-- differently - Python has elif_clause, Lua has elseif_statement - so the set
-- spans several languages rather than assuming one.
local BRANCH_NODES = {
  -- shared
  if_statement = true,
  switch_statement = true,
  conditional_expression = true,
  ternary_expression = true,
  -- python
  elif_clause = true,
  else_clause = true,
  except_clause = true,
  -- lua
  elseif_statement = true,
  else_statement = true,
  -- js / ts / java / go
  switch_case = true,
  case_clause = true,
  catch_clause = true,
  -- ruby
  when_clause = true,
  when = true,
}

---@param lang string
---@return table|nil
local function function_nodes_for(lang)
  if not lang then
    return nil
  end
  return FUNCTION_NODES[lang] or FUNCTION_NODES[lang:gsub("react$", "")]
end

-- Treesitter backend ---------------------------------------------------

---@param bufnr integer
---@param lang string
---@return table|nil parser
local function parser_for(bufnr, lang)
  local ok, parser = pcall(vim.treesitter.get_parser, bufnr, lang)
  if ok and parser then
    return parser
  end
  return nil
end

---Name of a function node, best effort across grammars.
---@param node userdata
---@param bufnr integer
---@return string
local function node_name(node, bufnr)
  for _, field in ipairs({ "name", "declarator" }) do
    local named = node:field(field)[1]
    if named then
      local ok, text = pcall(vim.treesitter.get_node_text, named, bufnr)
      if ok and text and text ~= "" then
        return (text:gsub("%s+", " "))
      end
    end
  end

  -- Anonymous functions are identified by position instead.
  local srow = node:range()
  return string.format("<anonymous@%d>", srow + 1)
end

---Is this function demonstrably private to the file?
---
---`nil` means "cannot tell", which R015 treats as "do not report". Guessing
---here is what made R015 flag exported JavaScript functions as dead code.
---@param node userdata
---@param lang string
---@param name string
---@return boolean|nil
local function is_private(node, lang, name)
  if lang == "python" then
    -- Convention: a leading underscore marks a module-private function.
    return name:match("^_") ~= nil
  end

  if lang == "lua" then
    -- `local function f()` keeps the first child token `local`.
    local first = node:child(0)
    return first ~= nil and first:type() == "local"
  end

  if lang:match("^javascript") or lang:match("^typescript") then
    -- Exported in any form means it is API, not dead code.
    local parent = node:parent()
    while parent do
      if parent:type():match("export") then
        return false
      end
      parent = parent:parent()
    end
    -- Not exported here, but module.exports assignments are invisible to this
    -- check, so stay silent rather than risk a false positive.
    return nil
  end

  return nil
end

---Is this function defined inside a class, and inside another function?
---
---Both matter to the dead-code rule. A method's callers are `obj.method()`,
---which this graph does not resolve, so "no callers here" says nothing about
---whether it is used. And a method nested inside another method is almost
---always an indentation mistake.
---@param node userdata
---@return boolean is_method
---@return boolean nested_in_function
local function enclosing(node)
  local is_method, nested = false, false
  local parent = node:parent()
  while parent do
    local kind = parent:type()
    if kind:match("class") then
      is_method = true
    elseif kind:match("function_definition") or kind:match("function_declaration") or kind:match("method") then
      nested = true
    end
    parent = parent:parent()
  end
  return is_method, nested
end

---Name of the first parameter, or nil. `self` marks a Python method.
---Every parameter name, in order.
---@param node userdata
---@param bufnr integer
---@return string[]
local function param_names(node, bufnr)
  local out = {}
  local params = node:field("parameters")[1] or node:field("parameter_list")[1]
  if not params then
    return out
  end
  for child in params:iter_children() do
    if child:named() then
      local ok, text = pcall(vim.treesitter.get_node_text, child, bufnr)
      if ok and text then
        -- "x: int = 3" -> "x"
        table.insert(out, (text:gsub("[%s:=,].*$", "")))
      end
    end
  end
  return out
end

---Identifiers mentioned anywhere in the body, as a set.
---@param node userdata
---@param bufnr integer
---@return table<string, boolean>
local function identifiers_used(node, bufnr)
  local used = {}
  local body = node:field("body")[1]
  if not body then
    return used
  end
  local stack = { body }
  while #stack > 0 do
    local current = table.remove(stack)
    if current:type() == "identifier" then
      local ok, text = pcall(vim.treesitter.get_node_text, current, bufnr)
      if ok and text then
        used[text] = true
      end
    end
    for child in current:iter_children() do
      table.insert(stack, child)
    end
  end
  return used
end

---@param node userdata
---@param bufnr integer
---@return string|nil
local function first_param_name(node, bufnr)
  local params = node:field("parameters")[1] or node:field("parameter_list")[1]
  if not params then
    return nil
  end
  for child in params:iter_children() do
    if child:named() then
      local ok, text = pcall(vim.treesitter.get_node_text, child, bufnr)
      if ok and text then
        return (text:gsub("[%s:,].*$", ""))
      end
    end
  end
  return nil
end

---@param node userdata
---@return integer
local function count_params(node)
  local params = node:field("parameters")[1] or node:field("parameter_list")[1]
  if not params then
    return 0
  end

  local n = 0
  for child in params:iter_children() do
    if child:named() and child:type() ~= "comment" then
      n = n + 1
    end
  end
  return n
end

---Walk a subtree collecting depth, loops, branches and calls.
---@param node userdata
---@param bufnr integer
---@param fn table accumulator
local function walk(node, bufnr, fn, depth, loop_depth)
  for child in node:iter_children() do
    if child:named() then
      local ctype = child:type()
      local next_depth = depth
      local next_loop = loop_depth

      if LOOP_NODES[ctype] then
        next_depth = depth + 1
        next_loop = loop_depth + 1
        if next_loop >= 2 then
          local srow = child:range()
          table.insert(fn.nested_loops, srow + 1)
        end
      elseif BRANCH_NODES[ctype] then
        next_depth = depth + 1
        fn.branches = fn.branches + 1
      end

      fn.max_depth = math.max(fn.max_depth, next_depth)

      if ctype == "call" or ctype == "call_expression" or ctype == "function_call" or ctype == "method_invocation" then
        local target = child:field("function")[1] or child:field("name")[1]
        if target then
          local ok, text = pcall(vim.treesitter.get_node_text, target, bufnr)
          if ok and text then
            table.insert(fn.calls, (text:gsub("%s+", "")))
            if loop_depth > 0 then
              local srow = child:range()
              table.insert(fn.calls_in_loop, { name = (text:gsub("%s+", "")), lnum = srow + 1 })
            end
          end
        end
      end

      walk(child, bufnr, fn, next_depth, next_loop)
    end
  end
end

---@param bufnr integer
---@param lang string
---@return table[]|nil
---Line of the first ERROR node, or nil when the file parses.
---@param root userdata
---@return integer|nil
local function first_parse_error(root)
  if not root:has_error() then
    return nil
  end
  local stack = { root }
  local earliest
  while #stack > 0 do
    local node = table.remove(stack)
    if node:type() == "ERROR" then
      local row = node:range()
      if earliest == nil or row < earliest then
        earliest = row
      end
    end
    for child in node:iter_children() do
      if child:has_error() or child:type() == "ERROR" then
        table.insert(stack, child)
      end
    end
  end
  return earliest and (earliest + 1) or nil
end

M._parse_error_lnum = nil

local function treesitter_functions(bufnr, lang)
  local types = function_nodes_for(lang)
  if not types then
    return nil
  end

  local parser = parser_for(bufnr, lang)
  if not parser then
    return nil
  end

  local ok, trees = pcall(parser.parse, parser)
  if ok and trees and trees[1] then
    M._parse_error_lnum = first_parse_error(trees[1]:root())
  end
  if not ok or not trees or not trees[1] then
    return nil
  end

  local functions = {}

  local function visit(node)
    if types[node:type()] then
      local srow, _, erow, _ = node:range()
      local fname = node_name(node, bufnr)
      local is_method, nested_in_function = enclosing(node)
      local fn = {
        name = fname,
        method = is_method,
        nested_in_function = nested_in_function,
        first_param = first_param_name(node, bufnr),
        param_names = param_names(node, bufnr),
        used_identifiers = identifiers_used(node, bufnr),
        private = is_private(node, lang, fname),
        start_lnum = srow + 1,
        end_lnum = erow + 1,
        line_count = erow - srow + 1,
        params = count_params(node),
        max_depth = 0,
        branches = 0,
        calls = {},
        calls_in_loop = {},
        nested_loops = {},
      }
      walk(node, bufnr, fn, 0, 0)
      table.insert(functions, fn)
    end

    for child in node:iter_children() do
      if child:named() then
        visit(child)
      end
    end
  end

  visit(trees[1]:root())
  return functions
end

-- Heuristic backend ----------------------------------------------------

local HEURISTIC = {
  python = { patterns = { "^(%s*)def%s+([%w_]+)%s*%(" }, indent = true },
  ruby = { patterns = { "^(%s*)def%s+([%w_%.]+)" }, indent = true },
  -- Lua delimits blocks with keywords, not braces.
  lua = { patterns = { "^(%s*)[%w_%.:]*%s*function%s*([%w_%.:]*)%s*%(" }, keywords = true },
  javascript = { patterns = { "^(%s*)[%w_%s%.]-function%s+([%w_]*)%s*%(" }, braces = true },
  typescript = { patterns = { "^(%s*)[%w_%s%.]-function%s+([%w_]*)%s*%(" }, braces = true },
  -- Go: methods carry a receiver in parentheses before the name, so the plain
  -- form must be tried only after the method form.
  go = {
    patterns = {
      "^(%s*)func%s+%([^)]*%)%s*([%w_]+)%s*%(",
      "^(%s*)func%s+([%w_]+)%s*%(",
    },
    braces = true,
  },
}

-- Lua keywords that open a block needing a matching `end`. `do` is excluded:
-- it always accompanies a for/while that is already counted, and counting both
-- would double the depth.
local LUA_OPENERS = { "function", "if", "for", "while" }

---Strip a trailing `--` comment, so `-- end of function` is not counted as a
---block terminator. Quote-aware enough for this purpose.
---@param line string
---@return string
local function strip_lua_comment(line)
  local quote, i = nil, 1
  while i <= #line do
    local ch = line:sub(i, i)
    if quote then
      if ch == "\\" then
        i = i + 1
      elseif ch == quote then
        quote = nil
      end
    elseif ch == '"' or ch == "'" then
      quote = ch
    elseif line:sub(i, i + 1) == "--" then
      return line:sub(1, i - 1)
    end
    i = i + 1
  end
  return line
end

-- Keyword sets for the heuristic metrics. Approximate by construction: these
-- match text, so a keyword inside a string or comment can be miscounted. Rules
-- that cannot tolerate that should check `graph.accurate`.
local LOOP_KEYWORDS = { "^%s*for%s", "^%s*while%s", "^%s*for%(", "^%s*while%(", "^%s*do%s*$", "%.forEach%s*%(" }
local BRANCH_KEYWORDS = {
  "^%s*if%s",
  "^%s*if%(",
  "^%s*elif%s",
  "^%s*else%s*if",
  "^%s*elsif%s",
  "^%s*case%s",
  "^%s*when%s",
  "^%s*catch%s",
  "^%s*except%s",
  "%?%s*[^%s]",
}

---Nesting, loops, branches and calls from indentation and keywords, for use
---when no parser is available.
---@param lines string[]
---@param fn table
---@param base_indent integer
local function heuristic_metrics(lines, fn, base_indent)
  local unit = nil -- inferred indentation step
  local loop_stack = {}

  for i = fn.start_lnum + 1, math.min(fn.end_lnum, #lines) do
    local line = lines[i]
    if line:match("%S") then
      local indent = #(line:match("^(%s*)") or "")
      local relative = math.max(0, indent - base_indent)

      if unit == nil and relative > 0 then
        unit = relative
      end
      local level = unit and unit > 0 and math.floor(relative / unit) or 0
      fn.max_depth = math.max(fn.max_depth, level)

      -- Pop loops we have dedented out of.
      while #loop_stack > 0 and indent <= loop_stack[#loop_stack] do
        table.remove(loop_stack)
      end

      for _, pattern in ipairs(LOOP_KEYWORDS) do
        if line:match(pattern) then
          if #loop_stack >= 1 then
            table.insert(fn.nested_loops, i)
          end
          table.insert(loop_stack, indent)
          break
        end
      end

      for _, pattern in ipairs(BRANCH_KEYWORDS) do
        if line:match(pattern) then
          fn.branches = fn.branches + 1
          break
        end
      end

      -- Calls: name( that is not a keyword and not a definition.
      if not line:match("^%s*def%s") and not line:match("function%s") then
        for name in line:gmatch("([%w_][%w_%.]*)%s*%(") do
          local bare = name:match("([%w_]+)$") or name
          if
            not vim.tbl_contains({
              "if",
              "for",
              "while",
              "switch",
              "catch",
              "return",
              "print",
              "def",
              "function",
              "elif",
              "and",
              "or",
              "not",
            }, bare)
          then
            table.insert(fn.calls, bare)
            if #loop_stack > 0 then
              -- Full dotted name: R014 distinguishes requests.get from dict.get.
              table.insert(fn.calls_in_loop, { name = name, lnum = i })
            end
          end
        end
      end
    end
  end
end

---Find function ranges without a parser. Less accurate by construction, and
---labelled as such so rules needing precision can decline.
---@param lines string[]
---@param lang string
---@return table[]|nil
local function heuristic_functions(lines, lang)
  local spec = HEURISTIC[lang] or HEURISTIC[(lang or ""):gsub("react$", "")]
  if not spec then
    return nil
  end

  local functions = {}

  for i, line in ipairs(lines) do
    local indent, name
    for _, pattern in ipairs(spec.patterns) do
      indent, name = line:match(pattern)
      if indent then
        break
      end
    end

    if indent then
      local fname = (name ~= "" and name) or string.format("<anonymous@%d>", i)
      local private
      if lang == "python" then
        private = fname:match("^_") ~= nil
      elseif lang == "lua" then
        private = line:match("^%s*local%s+function") ~= nil
      end

      local fn = {
        name = fname,
        private = private,
        start_lnum = i,
        params = select(2, (line:match("%((.-)%)") or ""):gsub("[^,]+", "")) + ((line:match("%(%s*%)") and -0) or 0),
        max_depth = 0,
        branches = 0,
        calls = {},
        calls_in_loop = {},
        nested_loops = {},
      }

      -- An empty parameter list counts as zero.
      if line:match("%(%s*%)") then
        fn.params = 0
      end

      -- End of the function: the next line at the same or lower indentation
      -- that is not blank (Python), or brace balance returning to zero.
      local last = #lines
      if spec.indent then
        for j = i + 1, #lines do
          local text = lines[j]
          if text:match("%S") then
            local this_indent = text:match("^(%s*)")
            if #this_indent <= #indent then
              last = j - 1
              break
            end
          end
        end
      elseif spec.keywords then
        -- Count block openers against `end`, which is how Lua nests.
        local depth = 0
        for j = i, #lines do
          local text = strip_lua_comment(lines[j])

          for _, keyword in ipairs(LUA_OPENERS) do
            local _, n = text:gsub("%f[%w_]" .. keyword .. "%f[^%w_]", "")
            depth = depth + n
          end

          local _, ends = text:gsub("%f[%w_]end%f[^%w_]", "")
          depth = depth - ends

          if j > i and depth <= 0 then
            last = j
            break
          end
        end
      else
        local depth = 0
        for j = i, #lines do
          local _, opens = lines[j]:gsub("{", "")
          local _, closes = lines[j]:gsub("}", "")
          depth = depth + opens - closes
          if j > i and depth <= 0 then
            last = j
            break
          end
        end
      end

      fn.end_lnum = last
      fn.line_count = last - i + 1
      heuristic_metrics(lines, fn, #indent)
      table.insert(functions, fn)
    end
  end

  return functions
end

-- Public interface -----------------------------------------------------

---Build (or fetch) the graph for a buffer.
---@param bufnr integer|nil
---@param opts table|nil { backend: "treesitter"|"heuristic" } to force a
---  backend, which the parity test uses to compare the two on one fixture
---@return table { functions, by_name, source, language, accurate }
function M.build(bufnr, opts)
  bufnr = (bufnr == nil or bufnr == 0) and vim.api.nvim_get_current_buf() or bufnr

  if not vim.api.nvim_buf_is_valid(bufnr) then
    return { functions = {}, by_name = {}, source = "none", language = "unknown" }
  end

  local forced = opts and opts.backend
  local tick = vim.api.nvim_buf_get_changedtick(bufnr)
  local cached = M._cache[bufnr]
  if cached and cached.tick == tick and not forced then
    return cached.graph
  end

  local lang = vim.api.nvim_get_option_value("filetype", { buf = bufnr })
  local functions, source

  if forced ~= "heuristic" then
    functions, source = treesitter_functions(bufnr, lang), "treesitter"
  end

  if not functions and forced ~= "treesitter" then
    local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
    functions, source = heuristic_functions(lines, lang), "heuristic"
  end

  if not functions then
    functions, source = {}, "none"
  end

  table.sort(functions, function(a, b)
    return a.start_lnum < b.start_lnum
  end)

  local by_name = {}
  for _, fn in ipairs(functions) do
    by_name[fn.name] = fn
    fn.called_by = {}
  end

  -- Invert the call edges, keeping only in-file targets.
  for _, fn in ipairs(functions) do
    for _, callee in ipairs(fn.calls) do
      local target = by_name[callee] or by_name[(callee:match("([%w_]+)$") or "")]
      if target and target ~= fn then
        table.insert(target.called_by, fn.name)
      end
    end
  end

  local graph = {
    -- Where the parse first broke, if it did. Structural analysis of a file
    -- that does not parse is partly guesswork, and saying so is more useful
    -- than quietly reporting nothing.
    parse_error_lnum = (source == "treesitter") and M._parse_error_lnum or nil,
    functions = functions,
    by_name = by_name,
    source = source,
    language = lang,
    -- Rules that need precise ranges should check this.
    accurate = source == "treesitter",
  }

  if not forced then
    M._cache[bufnr] = { tick = tick, graph = graph }
  end
  return graph
end

---@param bufnr integer
function M.forget(bufnr)
  M._cache[bufnr] = nil
end

---Human-readable summary for prompts and :PairDebug.
---@param graph table
---@return string
function M.summarise(graph)
  if #graph.functions == 0 then
    return ""
  end

  local parts = {}
  for _, fn in ipairs(graph.functions) do
    table.insert(parts, string.format("%s(%d params, lines %d-%d)", fn.name, fn.params, fn.start_lnum, fn.end_lnum))
  end
  return table.concat(parts, ", ")
end

return M
