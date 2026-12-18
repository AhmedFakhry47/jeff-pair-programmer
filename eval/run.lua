-- Offline evaluation harness (ISS-019).
--
--   nvim --headless -l eval/run.lua [--json] [--baseline eval/baseline.json]
--
-- Runs every enabled provider over eval/corpus/ and reports precision, recall
-- and latency percentiles per rule and in total. Output is deterministic:
-- no timestamps, no map iteration order, so the report can be committed as a
-- baseline and diffed.

local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")

-- Treesitter parsers built by scripts/install-parsers.sh. Neovim bundles only
-- a handful, and without python and javascript the structural rules fall back
-- to the heuristic - so CI would measure a different tool from the one people
-- run. Optional: absent, the accuracy-dependent rules simply decline.
local parser_dir = vim.env.PAIR_PARSER_DIR or (root .. "/.parsers")
if vim.fn.isdirectory(parser_dir .. "/parser") == 1 then
  vim.opt.runtimepath:prepend(parser_dir)
end

package.path = table.concat({
  root .. "/lua/?.lua",
  root .. "/lua/?/init.lua",
  package.path,
}, ";")
vim.opt.runtimepath:prepend(root)

local config = require("pair.config")
local context_builder = require("pair.core.context_builder")
local generator = require("pair.core.recommendation_generator")

-- Argument parsing ----------------------------------------------------
local args = { json = false, baseline = nil, tolerance = 0.0 }
local argv = vim.v.argv
for i, a in ipairs(argv) do
  if a == "--json" then
    args.json = true
  elseif a == "--baseline" then
    args.baseline = argv[i + 1]
  elseif a == "--tolerance" then
    args.tolerance = tonumber(argv[i + 1]) or 0.0
  end
end

local uv = vim.uv or vim.loop

---`print()` goes to stderr under `nvim --headless -l`, so the report would be
---invisible to `| python3 -m json.tool`. Write to stdout explicitly.
---@param s string
local function say(s)
  io.stdout:write(s .. "\n")
end

---@return string[] sorted corpus source files
local function corpus_files()
  local files = {}
  for name, kind in vim.fs.dir(root .. "/eval/corpus") do
    if kind == "file" and not name:match("%.expected%.json$") then
      table.insert(files, name)
    end
  end
  table.sort(files) -- deterministic ordering
  return files
end

local function read_json(path)
  local fd = io.open(path, "r")
  if not fd then
    return nil
  end
  local content = fd:read("*a")
  fd:close()
  local ok, decoded = pcall(vim.json.decode, content)
  return ok and decoded or nil
end

---Load a corpus file into a real buffer so the full capture path is exercised.
---@param name string
---@return integer bufnr
local function load_buffer(name, language)
  local bufnr = vim.api.nvim_create_buf(false, true)
  local lines = vim.fn.readfile(root .. "/eval/corpus/" .. name)
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)
  vim.api.nvim_set_option_value("filetype", language, { buf = bufnr })
  vim.api.nvim_set_option_value("buftype", "", { buf = bufnr })
  return bufnr
end

local function percentile(sorted, p)
  if #sorted == 0 then
    return 0
  end
  local idx = math.max(1, math.ceil(#sorted * p))
  return sorted[idx]
end

-- Evaluation ----------------------------------------------------------
local totals = { tp = 0, fp = 0, fn = 0, forbidden = 0 }
local per_rule = {}
local latencies = {}
local file_reports = {}

local function bump(rule, field)
  per_rule[rule] = per_rule[rule] or { tp = 0, fp = 0, fn = 0 }
  per_rule[rule][field] = per_rule[rule][field] + 1
end

for _, name in ipairs(corpus_files()) do
  local expected = read_json(root .. "/eval/corpus/" .. name:gsub("%.%w+$", "") .. ".expected.json")
  if not expected then
    error("missing .expected.json for corpus file: " .. name)
  end

  -- Evaluate with every rule enabled and no confidence floor, so the harness
  -- measures the rules themselves rather than the current filter settings.
  config.setup({
    filetypes = { expected.language },
    suggestions = { max_count = 1000, minimum_confidence = 0.0 },
    analysis = { depth = "buffer" },
  })

  local bufnr = load_buffer(name, expected.language)

  local started = uv.hrtime()
  local suggestions = generator.generate(context_builder.capture(bufnr))
  local elapsed_ms = (uv.hrtime() - started) / 1e6
  table.insert(latencies, elapsed_ms)

  -- Index what we produced, keyed rule:line. Titles are kept alongside
  -- because one rule can legitimately fire several times on one line - four
  -- unused parameters of the same function, say - and an expectation needs a
  -- way to name which one it means.
  local produced, produced_list, titles = {}, {}, {}
  for _, s in ipairs(suggestions) do
    local key = string.format("%s:%d", s.rule, s.lnum)
    produced[key] = true
    titles[key] = titles[key] or {}
    table.insert(titles[key], s.title or "")
    table.insert(produced_list, key)
  end
  table.sort(produced_list)

  local matched = {}
  local file_report = { file = name, missing = {}, unexpected = {}, forbidden = {} }

  -- Recall: every expected finding must be produced.
  for _, want in ipairs(expected.expected) do
    local key = string.format("%s:%d", want.rule, want.lnum)
    if produced[key] then
      matched[key] = true
      totals.tp = totals.tp + 1
      bump(want.rule, "tp")
    else
      totals.fn = totals.fn + 1
      bump(want.rule, "fn")
      table.insert(file_report.missing, key .. "  (" .. want.why .. ")")
    end
  end

  -- Precision: anything produced that was not expected is a false positive.
  for _, key in ipairs(produced_list) do
    if not matched[key] then
      totals.fp = totals.fp + 1
      bump(key:match("^(%w+):"), "fp")
      table.insert(file_report.unexpected, key)
    end
  end

  -- Forbidden findings are false positives we have explicitly regressed on
  -- before; firing one is a hard failure, not just a precision hit.
  for _, forbidden in ipairs(expected.false_positives or {}) do
    local key = string.format("%s:%d", forbidden.rule, forbidden.lnum)
    local fired = produced[key]

    -- With `title_match`, only a finding whose title matches counts. Without
    -- it, any finding at that rule and line does.
    if fired and forbidden.title_match then
      fired = false
      for _, title in ipairs(titles[key] or {}) do
        if title:match(forbidden.title_match) then
          fired = true
          break
        end
      end
    end

    if fired then
      totals.forbidden = totals.forbidden + 1
      table.insert(file_report.forbidden, key .. "  (" .. forbidden.why .. ")")
    end
  end

  table.insert(file_reports, file_report)
  vim.api.nvim_buf_delete(bufnr, { force = true })
end

-- Report --------------------------------------------------------------
local function div(a, b)
  if b == 0 then
    return 1.0
  end
  return a / b
end

local precision = div(totals.tp, totals.tp + totals.fp)
local recall = div(totals.tp, totals.tp + totals.fn)
local f1 = (precision + recall) > 0 and (2 * precision * recall / (precision + recall)) or 0

table.sort(latencies)

local rule_ids = vim.tbl_keys(per_rule)
table.sort(rule_ids)

local report = {
  corpus_files = #file_reports,
  totals = totals,
  precision = tonumber(string.format("%.4f", precision)),
  recall = tonumber(string.format("%.4f", recall)),
  f1 = tonumber(string.format("%.4f", f1)),
  per_rule = {},
  latency_ms = {
    p50 = tonumber(string.format("%.2f", percentile(latencies, 0.50))),
    p95 = tonumber(string.format("%.2f", percentile(latencies, 0.95))),
  },
}

for _, id in ipairs(rule_ids) do
  local r = per_rule[id]
  report.per_rule[id] = {
    tp = r.tp,
    fp = r.fp,
    fn = r.fn,
    precision = tonumber(string.format("%.4f", div(r.tp, r.tp + r.fp))),
    recall = tonumber(string.format("%.4f", div(r.tp, r.tp + r.fn))),
  }
end

if args.json then
  say(vim.json.encode(report))
else
  say(string.format("\ncorpus: %d files\n", report.corpus_files))
  say(string.format("%-8s %5s %5s %5s %10s %8s", "rule", "tp", "fp", "fn", "precision", "recall"))
  say(string.rep("-", 50))
  for _, id in ipairs(rule_ids) do
    local r = report.per_rule[id]
    say(string.format("%-8s %5d %5d %5d %10.2f %8.2f", id, r.tp, r.fp, r.fn, r.precision, r.recall))
  end
  say(string.rep("-", 50))
  say(string.format("%-8s %5d %5d %5d %10.2f %8.2f", "TOTAL", totals.tp, totals.fp, totals.fn, precision, recall))
  say(string.format("\nF1: %.4f    latency p50 %.2fms  p95 %.2fms", f1, report.latency_ms.p50, report.latency_ms.p95))

  for _, fr in ipairs(file_reports) do
    if #fr.missing > 0 or #fr.unexpected > 0 or #fr.forbidden > 0 then
      say("\n" .. fr.file)
      for _, m in ipairs(fr.missing) do
        say("  MISSING    " .. m)
      end
      for _, u in ipairs(fr.unexpected) do
        say("  UNEXPECTED " .. u)
      end
      for _, f in ipairs(fr.forbidden) do
        say("  FORBIDDEN  " .. f)
      end
    end
  end
end

-- Exit status ---------------------------------------------------------
local failed = false

if totals.forbidden > 0 then
  say(string.format("\nFAIL: %d forbidden finding(s) fired - these are known false positives", totals.forbidden))
  failed = true
end

if args.baseline then
  local base = read_json(args.baseline)
  if not base then
    say("\nFAIL: baseline not readable: " .. args.baseline)
    failed = true
  else
    for _, metric in ipairs({ "precision", "recall", "f1" }) do
      local drop = base[metric] - report[metric]
      if drop > args.tolerance then
        say(
          string.format(
            "\nFAIL: %s regressed %.4f -> %.4f (tolerance %.4f)",
            metric,
            base[metric],
            report[metric],
            args.tolerance
          )
        )
        failed = true
      end
    end
    if not failed then
      say("\nok: no regression against baseline")
    end
  end
end

-- NOTE: do NOT call vim.cmd("qall!") here. It exits the process with status 0
-- before os.exit() runs, so a failing suite would report success and CI would
-- stay green. os.exit() terminates and sets the status in one step.
os.exit(failed and 1 or 0)
