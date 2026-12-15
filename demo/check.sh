#!/usr/bin/env bash
#
# Prove the edited file is valid Python.
#
# compile(), not ast.parse(): the latter accepts `return` outside a function,
# so an earlier take passed its own check while being broken.
#
#   ./demo/check.sh          checks demo/out/smells.py
#   ./demo/check.sh build    checks demo/out/build.py
set -euo pipefail
target="demo/out/smells.py"
[ "${1:-}" = "build" ] && target="demo/out/build.py"
python3 -c "compile(open('$target').read(), '$target', 'exec'); print('$target compiles cleanly')"
