#!/usr/bin/env bash
#
# Capture real output from each demo scenario into demo/captured/.
#
# The slide deck embeds these files verbatim, so every panel, completion and
# timing shown in the deck came out of an actual run rather than being typed by
# hand. Re-run this after changing behaviour; if the deck and the tool diverge,
# that is a bug in one of them.
#
#   ./demo/capture.sh            rule scenarios only (no model needed)
#   ./demo/capture.sh --model    also capture completion and chat
#
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="$ROOT/demo/captured"
SCEN="$ROOT/demo/scenarios"
WITH_MODEL=0
[ "${1:-}" = "--model" ] && WITH_MODEL=1

mkdir -p "$OUT"
cd "$ROOT"

# Render the panel for a file and print it, exactly as a user would see it.
panel() {
  local file="$1" width="${2:-44}" extra="${3:-}"
  nvim --headless --clean --cmd "set rtp+=$ROOT" \
    -c "edit $file" \
    -c "lua require('pair').setup({ ui = { auto_open = true, width = $width }, auto_trigger = false $extra })" \
    -c "lua require('pair').analyze()" \
    -c "lua local ui = require('pair.ui.rendering_engine'); ui.open(); ui.render();
        for _, l in ipairs(vim.api.nvim_buf_get_lines(ui.state.buf, 0, -1, false)) do
          io.stdout:write(l .. '\n')
        end" \
    -c "qa!" 2>/dev/null
}

echo "==> 01 findings"
panel "$SCEN/01_findings.js" 44 > "$OUT/01_panel.txt"

echo "==> 02 false positives"
{
  printf 'findings reported: '
  nvim --headless --clean --cmd "set rtp+=$ROOT" -c "edit $SCEN/02_false_positives.js" \
    -c "lua require('pair').setup({ auto_trigger = false })" \
    -c "lua io.stdout:write(tostring(#require('pair').analyze()))" -c "qa!" 2>/dev/null
  printf '\n'
} > "$OUT/02_false_positives.txt"

echo "==> 03 sparse buffer"
{
  printf 'suggestions on a 5-character file: '
  nvim --headless --clean --cmd "set rtp+=$ROOT" -c "edit $SCEN/05_sparse.py" \
    -c "lua require('pair').setup({ providers = { 'rules', 'local_llm' }, local_llm = { enabled = true }, auto_trigger = false })" \
    -c "lua local d=false local n=0 require('pair.core.agent').analyze(0, function(r) n=#r d=true end)
        vim.wait(5000, function() return d end, 50) io.stdout:write(tostring(n))" \
    -c "qa!" 2>/dev/null
  printf '\n'
} > "$OUT/03_sparse.txt"

echo "==> 04 applying a fix"
{
  cp "$SCEN/04_fix_before.js" /tmp/pair_demo_fix.js
  echo "--- before ---"
  cat /tmp/pair_demo_fix.js
  nvim --headless --clean --cmd "set rtp+=$ROOT" -c "edit /tmp/pair_demo_fix.js" \
    -c "lua require('pair').setup({ ui = { auto_open = true }, auto_trigger = false })" \
    -c "lua require('pair').analyze()" \
    -c "lua local ui = require('pair.ui.rendering_engine')
        for i, s in ipairs(ui.state.suggestions) do if s.rule == 'R004' then ui.state.cursor = i end end
        require('pair.core.agent').accept()" \
    -c "write" -c "qa!" 2>/dev/null
  echo "--- after applying the R004 suggestion ---"
  cat /tmp/pair_demo_fix.js
} > "$OUT/04_fix.txt"

echo "==> 06 measured latency (rules)"
nvim --headless -l eval/run.lua 2>&1 | tail -6 > "$OUT/06_eval.txt"

if [ "$WITH_MODEL" = 1 ]; then
  echo "==> 07 model completion"
  {
    echo "cursor at the end of: reader = csv."
    printf 'completion inserted: '
    nvim --headless --clean --cmd "set rtp+=$ROOT" -c "edit $SCEN/03_completion.py" -c "normal G\$" \
      -c "lua require('pair').setup({ providers = { 'rules', 'local_llm' }, local_llm = { enabled = true, timeout_ms = 20000 }, auto_trigger = false })" \
      -c "lua local d=false local t=''
          require('pair.core.agent').analyze(0, function(r)
            for _, s in ipairs(r) do if s.provider == 'local_llm' then t = s.fix and s.fix.replacement[1] or s.text end end
            d = true
          end)
          vim.wait(30000, function() return d end, 50) io.stdout:write(t)" \
      -c "qa!" 2>/dev/null
    printf '\n'
  } > "$OUT/07_completion.txt"

  echo "==> 08 chat"
  nvim --headless --clean --cmd "set rtp+=$ROOT" -c "edit $SCEN/01_findings.js" \
    -c "lua require('pair').setup({ providers = { 'rules', 'local_llm' }, local_llm = { enabled = true }, chat = { max_tokens = 90 } })" \
    -c "lua local c = require('pair.chat') c.open()
        c.send('Why is eval(input) on line 11 dangerous?', 0)
        vim.wait(60000, function() return not c.state.streaming end, 50)
        for _, l in ipairs(vim.api.nvim_buf_get_lines(c.state.buf, 0, -1, false)) do io.stdout:write(l .. '\n') end" \
    -c "qa!" 2>/dev/null > "$OUT/08_chat.txt"
fi

echo
echo "captured into demo/captured/:"
ls -1 "$OUT"
