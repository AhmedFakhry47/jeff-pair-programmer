-- Test entry point: nvim --headless -l tests/run.lua
--
-- Runs the whole suite inside a real Neovim so specs exercise the genuine
-- `vim.*` API rather than a mock.

local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")

-- Treesitter parsers built by scripts/install-parsers.sh. Neovim bundles only
-- a handful, and without python and javascript the structural rules fall back
-- to the heuristic - so CI would measure a different tool from the one people
-- run. Optional: absent, the accuracy-dependent rules simply decline.
local parser_dir = vim.env.PAIR_PARSER_DIR or (root .. "/.parsers")
if vim.fn.isdirectory(parser_dir .. "/parser") == 1 then
  vim.opt.runtimepath:prepend(parser_dir)
end

-- Make `lua/` importable and expose plugin/ for the user-command spec.
package.path = table.concat({
  root .. "/lua/?.lua",
  root .. "/lua/?/init.lua",
  package.path,
}, ";")
vim.opt.runtimepath:prepend(root)

local harness = require("tests.harness")

local exit_code = harness.run({
  "tests.config_spec",
  "tests.debounce_spec",
  "tests.rules_spec",
  "tests.graph_spec",
  "tests.apply_spec",
  "tests.focus_spec",
  "tests.live_spec",
  "tests.ghost_spec",
  "tests.layout_spec",
  "tests.resize_spec",
  "tests.auto_apply_spec",
  "tests.context_spec",
  "tests.prompt_spec",
  "tests.state_spec",
  "tests.generator_spec",
  "tests.providers_spec",
  "tests.local_llm_spec",
  "tests.chat_spec",
  "tests.feedback_spec",
  "tests.ranker_spec",
  "tests.fix_spec",
  "tests.multiline_spec",
  "tests.integration_spec",
})

-- NOTE: do NOT call vim.cmd("qall!") here. It exits the process with status 0
-- before os.exit() runs, so a failing suite would report success and CI would
-- stay green. os.exit() terminates and sets the status in one step.
os.exit(exit_code)
