#!/usr/bin/env bash
#
# Build the treesitter parsers the structural rules need.
#
# Neovim bundles only c, lua, vim, vimdoc, query and markdown. Without python
# and javascript the graph falls back to the line-based heuristic, the
# accuracy-dependent rules decline, and CI silently measures a different tool
# from the one people run. This builds them from pinned sources.
#
#   ./scripts/install-parsers.sh            -> .parsers/parser/*.so
#   PAIR_PARSER_DIR=... to override the destination
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DEST="${PAIR_PARSER_DIR:-$ROOT/.parsers}"
mkdir -p "$DEST/parser"

# Pinned: a parser that changes under us would move the eval numbers without
# any change to this repository.
build() {
  local lang="$1" repo="$2" rev="$3" subdir="${4:-}"
  if [ -f "$DEST/parser/$lang.so" ]; then
    echo "==> $lang already built"
    return
  fi

  local work
  work="$(mktemp -d)"
  git clone --quiet --filter=blob:none "$repo" "$work"
  git -C "$work" checkout --quiet "$rev"

  local src="$work/${subdir:+$subdir/}src"
  local files=("$src/parser.c")
  [ -f "$src/scanner.c" ] && files+=("$src/scanner.c")

  echo "==> building $lang"
  cc -o "$DEST/parser/$lang.so" -I"$src" "${files[@]}" \
    -shared -Os -fPIC -std=c11 -lstdc++ 2>/dev/null \
    || cc -o "$DEST/parser/$lang.so" -I"$src" "${files[@]}" -shared -Os -fPIC -std=c11

  rm -rf "$work"
}

build python     https://github.com/tree-sitter/tree-sitter-python     v0.23.6
build javascript https://github.com/tree-sitter/tree-sitter-javascript v0.23.1

echo "==> parsers in $DEST/parser:"
ls -1 "$DEST/parser"
