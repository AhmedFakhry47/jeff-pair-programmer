#!/usr/bin/env bash
#
# Reproduce demo/pair-demo.gif from scratch.
#
#   ./demo/record.sh
#
# Resets both scratch files from their tracked fixtures, pre-loads the model so
# the latency on camera is warm latency, then records. Requires vhs and a
# running ollama with qwen2.5-coder:3b.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

command -v vhs >/dev/null || { echo "vhs not installed: brew install vhs" >&2; exit 1; }
curl -s --max-time 3 http://localhost:11434/api/version >/dev/null \
  || { echo "ollama is not reachable at localhost:11434" >&2; exit 1; }

mkdir -p demo/out
cp demo/scenarios/07_smells.py demo/out/smells.py
cp demo/scenarios/08_build.py demo/out/build.py

echo "==> warming the model"
bash demo/warm.sh

echo "==> recording"
vhs demo/linkedin.tape

echo "==> verifying both edited files still compile"
./demo/check.sh
./demo/check.sh build

cp demo/out/pair-demo.gif demo/pair-demo.gif
echo "==> demo/pair-demo.gif updated"
