---Indentation helpers shared by the completion providers and the apply path.
---
---Model output carries the model's own indentation, which may use tabs where
---the buffer uses spaces, or a different width. It must be normalised to the
---buffer before it is shown *or* inserted - and by the same code, otherwise the
---preview and the inserted result disagree.
local M = {}

---The buffer's own indentation unit: tabs, or N spaces.
---@param bufnr integer
---@return string
function M.indent_unit(bufnr)
  if not vim.api.nvim_get_option_value("expandtab", { buf = bufnr }) then
    return "\t"
  end
  local sw = vim.api.nvim_get_option_value("shiftwidth", { buf = bufnr })
  if sw == 0 then
    sw = vim.api.nvim_get_option_value("tabstop", { buf = bufnr })
  end
  return string.rep(" ", math.max(1, sw))
end

---Display width of leading whitespace, counting a tab as `tabstop` columns.
---@param text string
---@param tabstop integer
---@return integer
function M.indent_width(text, tabstop)
  local width = 0
  for i = 1, #text do
    local ch = text:sub(i, i)
    if ch == " " then
      width = width + 1
    elseif ch == "\t" then
      width = width + tabstop
    else
      break
    end
  end
  return width
end

---Re-indent model output to match the buffer (ISS-025).
---
---The model emits its own indentation, which may use tabs where the buffer
---uses spaces, or a different width. Inserting it verbatim corrupts the file.
---The first line is left alone: it continues the line the cursor is on.
---@param lines string[]
---@param bufnr integer
---@param base_indent string leading whitespace of the cursor line
---@return string[]
---@param lines string[]
---@param bufnr integer
---@param base_indent string
---@param first_line_absolute boolean|nil line 1 carries real indentation
---@return string[]
function M.reindent(lines, bufnr, base_indent, first_line_absolute)
  if #lines <= 1 then
    return lines
  end

  local tabstop = vim.api.nvim_get_option_value("tabstop", { buf = bufnr })
  local unit = M.indent_unit(bufnr)

  -- Continuation lines carry ABSOLUTE file indentation, not indentation
  -- relative to the insertion point. Measured from qwen2.5-coder completing
  -- inside a function body at indent 4:
  --
  --   line 1  indent 0   'return {'                  <- prefix supplied it
  --   line 2  indent 8   "    'total': sum(...),"
  --   line 4  indent 4   '}'
  --
  -- So the shallowest continuation line sits at the SAME level as the line the
  -- cursor is on. Adding base_indent to every line doubled the indentation;
  -- the shallowest must be anchored to it instead.
  local widths = {}
  local min_width
  for i = 2, #lines do
    if lines[i]:match("%S") then
      local width = M.indent_width(lines[i], tabstop)
      widths[width] = true
      if min_width == nil or width < min_width then
        min_width = width
      end
    end
  end

  if min_width == nil then
    return { lines[1] }
  end

  -- When the prefix ended at column 0, the model indents line 1 too, and that
  -- indent is the block's base level - a better reference than the minimum
  -- over continuation lines, which guesses.
  --
  -- Mid-line it is the opposite: line 1 continues text the prefix already
  -- indented, so its leading whitespace is 0 and means nothing. Anchoring to
  -- it there would push every continuation line one level too deep. The caller
  -- knows which case it is; this function cannot tell.
  if first_line_absolute and lines[1]:match("%S") then
    local first_width = M.indent_width(lines[1], tabstop)
    if first_width < min_width then
      min_width = first_width
      widths[first_width] = true
    end
  end

  -- The model's own indentation step: the smallest gap between the distinct
  -- widths it used. Falls back to the buffer's shiftwidth.
  local sorted = {}
  for width in pairs(widths) do
    table.insert(sorted, width)
  end
  table.sort(sorted)

  local step
  for i = 2, #sorted do
    local gap = sorted[i] - sorted[i - 1]
    if gap > 0 and (step == nil or gap < step) then
      step = gap
    end
  end
  if step == nil or step == 0 then
    step = vim.api.nvim_get_option_value("shiftwidth", { buf = bufnr })
    if step == 0 then
      step = tabstop
    end
  end

  local out = { lines[1] }
  for i = 2, #lines do
    local line = lines[i]
    if not line:match("%S") then
      table.insert(out, "")
    else
      local levels = math.floor((M.indent_width(line, tabstop) - min_width) / step + 0.5)
      if levels < 0 then
        levels = 0
      end
      table.insert(out, base_indent .. unit:rep(levels) .. (line:gsub("^%s+", "")))
    end
  end

  -- Trailing blank lines are noise from the generation stopping.
  while #out > 1 and out[#out] == "" do
    table.remove(out)
  end

  return out
end

---The indentation a blank line should carry, inferred from the code above it.
---
---The model picks its own indentation when the FIM prefix ends at column 0,
---and it picks wrong: completing a function body at depth 4 it emitted 8
---spaces, which Python rejects outright. The buffer knows better - the
---previous non-blank line's indent, plus one level if that line opens a block.
---@param bufnr integer
---@param lnum integer 1-indexed
---@return string
function M.for_blank_line(bufnr, lnum)
  local unit = M.indent_unit(bufnr)
  local lang = vim.api.nvim_get_option_value("filetype", { buf = bufnr })

  for probe = lnum - 1, 1, -1 do
    local line = vim.api.nvim_buf_get_lines(bufnr, probe - 1, probe, false)[1] or ""
    if line:match("%S") then
      local base = line:match("^(%s*)") or ""
      local opens_block
      if lang == "python" then
        opens_block = line:match(":%s*$") ~= nil
      else
        opens_block = line:match("[{%(%[]%s*$") ~= nil
      end
      return opens_block and (base .. unit) or base
    end
  end

  return ""
end

return M
