#!/usr/bin/env bash
#
# Set up neovim-pair-agent and everything it can optionally use.
#
# Safe by default: checks prerequisites and installs developer tooling, but
# never touches your Neovim config, never downloads a model, and never installs
# anything you did not ask for. Everything invasive is behind an explicit flag.
#
#   ./scripts/setup.sh                 check prerequisites + dev tooling
#   ./scripts/setup.sh --with-model    also install ollama and pull the model
#   ./scripts/setup.sh --with-config   also write a plugin spec into your config
#   ./scripts/setup.sh --dev           also set up the Python sidecar (uv)
#   ./scripts/setup.sh --all           everything above
#   ./scripts/setup.sh --check         report only, change nothing
#   ./scripts/setup.sh --dry-run       print what would happen
#
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MODEL="${PAIR_MODEL:-qwen2.5-coder:3b}"
MIN_NVIM_MINOR=10

WITH_MODEL=0
WITH_CONFIG=0
WITH_DEV=0
CHECK_ONLY=0
DRY_RUN=0

# --- output ------------------------------------------------------------------
if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then
  B=$'\033[1m'; G=$'\033[32m'; Y=$'\033[33m'; R=$'\033[31m'; D=$'\033[2m'; N=$'\033[0m'
else
  B=''; G=''; Y=''; R=''; D=''; N=''
fi

step()  { printf '\n%s==>%s %s%s%s\n' "$B" "$N" "$B" "$1" "$N"; }
ok()    { printf '  %s✓%s %s\n' "$G" "$N" "$1"; }
warn()  { printf '  %s!%s %s\n' "$Y" "$N" "$1"; }
fail()  { printf '  %s✗%s %s\n' "$R" "$N" "$1"; }
info()  { printf '  %s%s%s\n' "$D" "$1" "$N"; }
die()   { printf '\n%serror:%s %s\n' "$R" "$N" "$1" >&2; exit 1; }

run() {
  if [ "$DRY_RUN" = 1 ]; then
    printf '  %swould run:%s %s\n' "$D" "$N" "$*"
    return 0
  fi
  "$@"
}

have() { command -v "$1" >/dev/null 2>&1; }

LUAROCKS_BIN="$HOME/.luarocks/bin"

# luacheck is usually installed to ~/.luarocks/bin, which is often not on PATH.
have_luacheck() { have luacheck || [ -x "$LUAROCKS_BIN/luacheck" ]; }

luacheck_note() {
  if ! have luacheck && [ -x "$LUAROCKS_BIN/luacheck" ]; then
    warn "luacheck is installed but not on PATH"
    info "add to your shell profile:  export PATH=\"\$HOME/.luarocks/bin:\$PATH\""
  fi
}

# --- arguments ----------------------------------------------------------------
while [ $# -gt 0 ]; do
  case "$1" in
    --with-model)  WITH_MODEL=1 ;;
    --with-config) WITH_CONFIG=1 ;;
    --dev)         WITH_DEV=1 ;;
    --all)         WITH_MODEL=1; WITH_CONFIG=1; WITH_DEV=1 ;;
    --check)       CHECK_ONLY=1 ;;
    --dry-run)     DRY_RUN=1 ;;
    -h|--help)     sed -n '3,20p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *)             die "unknown option: $1 (try --help)" ;;
  esac
  shift
done

printf '%sneovim-pair-agent setup%s\n' "$B" "$N"
info "repository: $REPO_ROOT"
[ "$DRY_RUN" = 1 ] && warn "dry run: nothing will be changed"
[ "$CHECK_ONLY" = 1 ] && warn "check only: nothing will be changed"

# --- 1. required: Neovim ------------------------------------------------------
step "Required: Neovim >= 0.$MIN_NVIM_MINOR"

if ! have nvim; then
  fail "nvim not found"
  info "install it with:  brew install neovim"
  die "Neovim is required"
fi

NVIM_VERSION="$(nvim --version | head -1 | sed 's/^NVIM v//')"
NVIM_MINOR="$(printf '%s' "$NVIM_VERSION" | cut -d. -f2)"
if [ "${NVIM_MINOR:-0}" -lt "$MIN_NVIM_MINOR" ]; then
  fail "Neovim $NVIM_VERSION is too old"
  info "0.$MIN_NVIM_MINOR+ is required: vim.system, vim.fs.joinpath and"
  info "vim.list_slice are used unguarded. Upgrade with: brew upgrade neovim"
  die "Neovim >= 0.$MIN_NVIM_MINOR is required"
fi
ok "Neovim $NVIM_VERSION"

# --- 2. the plugin itself loads -----------------------------------------------
step "Verifying the plugin loads"

LOAD_OUTPUT="$(nvim --headless --clean --cmd "set rtp+=$REPO_ROOT" \
  -c "lua require('pair').setup({})" \
  -c "lua io.stdout:write('version ' .. require('pair').version)" \
  -c "qa!" 2>&1 || true)"

case "$LOAD_OUTPUT" in
  *"version "*)
    ok "loads cleanly ($(printf '%s' "$LOAD_OUTPUT" | tr -d '\n'))"
    ;;
  *)
    fail "the plugin did not load"
    printf '%s\n' "$LOAD_OUTPUT"
    die "plugin failed to load from $REPO_ROOT"
    ;;
esac

# --- 3. developer tooling -----------------------------------------------------
step "Developer tooling (for make lint / make format)"

if [ "$CHECK_ONLY" = 1 ]; then
  have stylua   && ok "stylua $(stylua --version | awk '{print $2}')" || warn "stylua not installed"
  if have_luacheck; then ok "luacheck present"; luacheck_note; else warn "luacheck not installed"; fi
else
  if have stylua; then
    ok "stylua $(stylua --version | awk '{print $2}')"
  elif have brew; then
    info "installing stylua"
    run brew install stylua
    ok "stylua installed"
  else
    warn "stylua missing and Homebrew not found - skipping"
  fi

  if have_luacheck; then
    ok "luacheck present"
    luacheck_note
  elif have brew; then
    # luacheck MUST be built against Lua 5.1/LuaJIT. The obvious
    # `luarocks install luacheck` against Lua 5.4+ produces a binary that
    # fails to load its own modules at runtime.
    info "installing luacheck (against LuaJIT - the 5.4 build does not work)"
    run brew install luajit luarocks
    LUAJIT_PREFIX="$(brew --prefix luajit 2>/dev/null || echo /opt/homebrew/opt/luajit)"
    run luarocks --lua-dir="$LUAJIT_PREFIX" --lua-version=5.1 install luacheck
    if [ "$DRY_RUN" != 1 ]; then
      if [ -x "$HOME/.luarocks/bin/luacheck" ]; then
        ok "luacheck installed to ~/.luarocks/bin"
        warn "add it to PATH:  export PATH=\"\$HOME/.luarocks/bin:\$PATH\""
      else
        warn "luacheck install did not produce ~/.luarocks/bin/luacheck"
      fi
    fi
  else
    warn "luacheck missing and Homebrew not found - skipping"
  fi
fi

# --- 4. optional: local model -------------------------------------------------
step "Optional: local model (completions and chat)"

if [ "$WITH_MODEL" = 0 ]; then
  if have ollama; then
    info "ollama is installed; re-run with --with-model to pull $MODEL"
  else
    info "not requested. Re-run with --with-model to install ollama and pull $MODEL"
  fi
else
  if ! have ollama; then
    if have brew; then
      info "installing ollama"
      run brew install ollama
    else
      die "ollama not found and Homebrew unavailable; see https://ollama.com"
    fi
  fi
  ok "ollama present"

  if ! curl -fsS --max-time 3 http://localhost:11434/api/version >/dev/null 2>&1; then
    warn "the ollama daemon is not running"
    info "start it with:  ollama serve   (or: brew services start ollama)"
  else
    ok "daemon reachable at http://localhost:11434"
  fi

  # Ask the daemon rather than parsing `ollama list`: the API is stable, and
  # the tag must match EXACTLY - having qwen2.5-coder:14b does not mean
  # qwen2.5-coder:3b is available.
  model_present() {
    if curl -fsS --max-time 5 http://localhost:11434/api/tags 2>/dev/null \
      | tr ',' '\n' | grep -q "\"name\":\"$MODEL\""; then
      return 0
    fi
    # Fallback for a stopped daemon: exact match on the first CLI column.
    ollama list 2>/dev/null | awk 'NR>1 {print $1}' | grep -qx "$MODEL"
  }

  if model_present; then
    ok "model $MODEL already pulled"
  else
    info "pulling $MODEL (about 2GB, this takes a few minutes)"
    run ollama pull "$MODEL"
    ok "model $MODEL ready"
  fi
fi

# --- 5. optional: Python sidecar ----------------------------------------------
step "Optional: Python sidecar (ranker training)"

if [ "$WITH_DEV" = 0 ]; then
  info "not requested. Re-run with --dev to set up tools/ (uv)"
elif ! have uv; then
  warn "uv not found"
  info "install it with:  brew install uv   (or see https://docs.astral.sh/uv/)"
else
  info "syncing tools/"
  run sh -c "cd '$REPO_ROOT/tools' && uv sync --quiet"
  ok "sidecar ready:  cd tools && uv run pair-ranker --help"
fi

# --- 6. optional: install into the user's Neovim config -----------------------
step "Optional: install into your Neovim config"

CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/nvim"
SPEC_FILE="$CONFIG_DIR/lua/plugins/pair.lua"

if [ "$WITH_CONFIG" = 0 ]; then
  info "not requested. Re-run with --with-config to write a lazy.nvim spec"
  info "or add this yourself:"
  printf '\n'
  cat <<LUA
    {
      dir = "$REPO_ROOT",
      main = "pair",
      event = "VeryLazy",
      opts = {},
    }
LUA
elif [ "$CHECK_ONLY" = 1 ]; then
  info "check only: would write $SPEC_FILE"
else
  if [ ! -d "$CONFIG_DIR" ]; then
    warn "no Neovim config at $CONFIG_DIR - skipping"
    info "the spec above works with lazy.nvim once you have one"
  else
    if [ -f "$SPEC_FILE" ]; then
      BACKUP="$SPEC_FILE.bak.$(date +%Y%m%d%H%M%S)"
      info "existing spec found; backing up to $(basename "$BACKUP")"
      run cp "$SPEC_FILE" "$BACKUP"
    fi

    run mkdir -p "$(dirname "$SPEC_FILE")"
    if [ "$DRY_RUN" != 1 ]; then
      cat > "$SPEC_FILE" <<LUA
-- neovim-pair-agent
-- Written by scripts/setup.sh. Safe to edit.
return {
  {
    dir = "$REPO_ROOT",
    -- Required: lazy.nvim would otherwise infer the module from the directory
    -- name and call require("jeff_pair_programmer").setup(), which does not
    -- exist - the plugin would load but never actually start.
    main = "pair",
    event = "VeryLazy",
    opts = {
      -- Uncomment to enable local model completions and :PairChat.
      -- Requires a running ollama daemon with $MODEL pulled.
      -- providers = { "rules", "local_llm" },
      -- local_llm = { enabled = true, model = "$MODEL" },

      -- Uncomment to log accept/reject outcomes locally (hashed features
      -- only, never source text) so the ranker can be trained.
      -- feedback = { enabled = true },
    },
  },
}
LUA
      ok "wrote $SPEC_FILE"
      info "lazy.nvim will pick it up on next start if it loads lua/plugins/"
    fi
  fi
fi

# --- 7. verification ----------------------------------------------------------
step "Verification"

if [ "$CHECK_ONLY" = 1 ] || [ "$DRY_RUN" = 1 ]; then
  info "skipped (use a plain run to execute the test suite)"
else
  if (cd "$REPO_ROOT" && make test >/tmp/pair-setup-test.log 2>&1); then
    ok "test suite: $(grep -o '[0-9]* passed' /tmp/pair-setup-test.log | tail -1)"
  else
    fail "test suite failed - see /tmp/pair-setup-test.log"
  fi

  if (cd "$REPO_ROOT" && make smoke >/dev/null 2>&1); then
    ok "smoke test: loads with zero error output"
  else
    fail "smoke test failed"
  fi

  if (cd "$REPO_ROOT" && make eval >/dev/null 2>&1); then
    ok "eval: no regression against the committed baseline"
  else
    fail "eval regressed"
  fi
fi

# --- 8. what to do next -------------------------------------------------------
step "Try it"

cat <<EOF
  A scratch file with several findings:

    mkdir -p /tmp/pairtry && cd /tmp/pairtry
    printf 'function f(user) {\\n  console.log(user);\\n  if (user == null) { return; }\\n  // TODO: validate\\n}\\n' > demo.js
    nvim --clean --cmd "set rtp+=$REPO_ROOT" -c "lua require('pair').setup({})" demo.js

  In the panel:  j/k move   <CR> apply or jump   x dismiss   q close
  Anywhere:      <leader>ap toggle panel   <leader>ax explain

  Diagnostics:   :checkhealth pair
EOF

if [ "$WITH_MODEL" = 1 ]; then
  cat <<EOF

  With the model:

    nvim --clean --cmd "set rtp+=$REPO_ROOT" \\
      -c "lua require('pair').setup({ providers = {'rules','local_llm'}, local_llm = { enabled = true } })" demo.js

    :PairChat is this function safe?
EOF
fi

printf '\n%sdone%s\n' "$G" "$N"
