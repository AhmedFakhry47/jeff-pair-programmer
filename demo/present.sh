#!/usr/bin/env bash
#
# Present demo/slides.md, or walk the live scenarios in Neovim.
#
#   ./demo/present.sh            slides (presenterm if available, else pager)
#   ./demo/present.sh --live     open each scenario in Neovim, one at a time
#   ./demo/present.sh --refresh  re-capture the real output, then present
#
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SLIDES="$ROOT/demo/slides.md"

case "${1:-}" in
  --refresh)
    echo "re-capturing real output..."
    "$ROOT/demo/capture.sh" --model
    echo "regenerate the deck with: python3 demo/build.py" >&2
    ;;
  --live)
    cat <<'EOF'
Live walkthrough. Each step opens Neovim; :qa! moves to the next.

  1. findings          four rules firing on one file
  2. false positives   lines that look wrong and are not
  3. completion        model completes from a goal comment
  4. chat              :PairChat about the buffer

In the panel:  j/k move   <CR> apply   x dismiss   q close
From the code: <leader>aj / <leader>ak select, <leader>aa apply

EOF
    read -r -p "press enter to start... " _

    step() {
      printf '\n=== %s ===\n%s\n\n' "$1" "$2"
      read -r -p "enter to open... " _
      shift 2
      nvim "$@"
    }

    step "1/4 findings" "Four categories at once. Note the * markers." \
      --cmd "set rtp+=$ROOT" -c "lua require('pair').setup({})" "$ROOT/demo/scenarios/01_findings.js"

    step "2/4 false positives" "Should report nothing at all." \
      --cmd "set rtp+=$ROOT" -c "lua require('pair').setup({})" "$ROOT/demo/scenarios/02_false_positives.js"

    step "3/4 completion" "Cursor is at the end. Wait ~0.3s, then <leader>aa." \
      --cmd "set rtp+=$ROOT" \
      -c "lua require('pair').setup({ providers = { 'rules', 'local_llm' }, local_llm = { enabled = true } })" \
      -c "normal G\$" "$ROOT/demo/scenarios/03_completion.py"

    step "4/4 chat" "Try :PairChat what does this file do?" \
      --cmd "set rtp+=$ROOT" \
      -c "lua require('pair').setup({ providers = { 'rules', 'local_llm' }, local_llm = { enabled = true } })" \
      "$ROOT/demo/scenarios/01_findings.js"

    echo "done."
    exit 0
    ;;
esac

if command -v presenterm >/dev/null 2>&1; then
  exec presenterm "$SLIDES"
elif command -v slides >/dev/null 2>&1; then
  exec slides "$SLIDES"
else
  echo "No presenter found. Showing the deck in a pager." >&2
  echo "For slide-by-slide: brew install presenterm" >&2
  echo >&2
  exec "${PAGER:-less}" "$SLIDES"
fi
