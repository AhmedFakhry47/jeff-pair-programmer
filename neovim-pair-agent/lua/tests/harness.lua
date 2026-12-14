-- Minimal test harness.
--
-- Runs inside Neovim (`nvim --headless -l`) so tests get the *real* `vim.*`
-- API instead of a hand-written mock. No external dependency (no plenary,
-- no busted) is required to run the suite.

local M = {}

M.results = { passed = 0, failed = 0, errors = {} }

local current_describe = ""

---@param name string
---@param fn function
function M.describe(name, fn)
  local previous = current_describe
  current_describe = previous == "" and name or (previous .. " > " .. name)
  local ok, err = pcall(fn)
  if not ok then
    M.results.failed = M.results.failed + 1
    table.insert(M.results.errors, { name = current_describe, err = tostring(err) })
  end
  current_describe = previous
end

---@param name string
---@param fn function
function M.it(name, fn)
  local label = current_describe .. " > " .. name
  local ok, err = pcall(fn)
  if ok then
    M.results.passed = M.results.passed + 1
    io.write(string.format("  ok   %s\n", label))
  else
    M.results.failed = M.results.failed + 1
    table.insert(M.results.errors, { name = label, err = tostring(err) })
    io.write(string.format("  FAIL %s\n       %s\n", label, tostring(err)))
  end
end

-- Assertions -----------------------------------------------------------

local function fail(msg, ...)
  error(string.format(msg, ...), 3)
end

M.expect = {}

function M.expect.truthy(value, label)
  if not value then
    fail("expected truthy%s, got %s", label and (" (" .. label .. ")") or "", vim.inspect(value))
  end
end

function M.expect.falsy(value, label)
  if value then
    fail("expected falsy%s, got %s", label and (" (" .. label .. ")") or "", vim.inspect(value))
  end
end

function M.expect.equal(actual, expected, label)
  if actual ~= expected then
    fail(
      "expected %s, got %s%s",
      vim.inspect(expected),
      vim.inspect(actual),
      label and (" (" .. label .. ")") or ""
    )
  end
end

function M.expect.same(actual, expected)
  if not vim.deep_equal(actual, expected) then
    fail("expected %s, got %s", vim.inspect(expected), vim.inspect(actual))
  end
end

function M.expect.no_error(fn, label)
  local ok, err = pcall(fn)
  if not ok then
    fail("expected no error%s, got: %s", label and (" (" .. label .. ")") or "", tostring(err))
  end
end

function M.expect.error(fn)
  if pcall(fn) then
    fail("expected an error, but the call succeeded")
  end
end

function M.expect.matches(str, pattern)
  if type(str) ~= "string" or not str:match(pattern) then
    fail("expected %s to match %q", vim.inspect(str), pattern)
  end
end

-- Helpers --------------------------------------------------------------

---Create a scratch buffer with contents and a filetype.
---@param lines string[]
---@param filetype string
---@return integer bufnr
function M.make_buffer(lines, filetype)
  local bufnr = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)
  vim.api.nvim_set_option_value("filetype", filetype, { buf = bufnr })
  -- nvim_create_buf(_, true) sets buftype=nofile, and the agent deliberately
  -- skips special buffers. Clear it so the buffer looks like a real file.
  vim.api.nvim_set_option_value("buftype", "", { buf = bufnr })
  return bufnr
end

---Block until `predicate` is true or the timeout elapses.
---@param timeout_ms integer
---@param predicate function
---@return boolean
function M.wait_for(timeout_ms, predicate)
  return vim.wait(timeout_ms, predicate, 10)
end

---@param files string[] module names
---@return integer exit code
function M.run(files)
  for _, file in ipairs(files) do
    io.write(string.format("\n%s\n", file))
    local ok, err = pcall(require, file)
    if not ok then
      M.results.failed = M.results.failed + 1
      table.insert(M.results.errors, { name = file, err = tostring(err) })
      io.write(string.format("  FAIL (load) %s\n       %s\n", file, tostring(err)))
    end
  end

  io.write(string.format("\n%d passed, %d failed\n", M.results.passed, M.results.failed))

  if M.results.failed > 0 then
    io.write("\nfailures:\n")
    for _, failure in ipairs(M.results.errors) do
      io.write(string.format("  - %s\n    %s\n", failure.name, failure.err))
    end
    return 1
  end

  return 0
end

return M
