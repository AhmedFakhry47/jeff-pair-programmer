# pair-tools

Python sidecar for `neovim-pair-agent`. **Dev-time only.**

The plugin is pure Lua and must never require Python at runtime. The only thing
this sidecar produces is *data* (`ranker.json`), which the plugin reads with its
own Lua JSON decoder. A test asserts that no file under `lua/` references
Python.

## Setup

```bash
cd tools
uv sync
```

## Train the acceptance ranker

```bash
uv run pair-ranker train                    # reads the default feedback log
uv run pair-ranker train --input path.jsonl --output ../ranker.json
uv run pair-ranker inspect ../ranker.json   # human-readable weights
```

`train` refuses to run on fewer than 200 labelled records and reports held-out
AUC against a per-rule accept-rate baseline. If it does not beat that baseline,
it says so — shipping a model that is worse than counting is worse than
shipping nothing.
