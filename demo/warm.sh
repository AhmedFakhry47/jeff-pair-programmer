#!/usr/bin/env bash
# Load the model into memory so the recorded latency is warm latency.
curl -s http://localhost:11434/api/generate -d '{
  "model": "qwen2.5-coder:3b",
  "prompt": "<|fim_prefix|>def f():\n    <|fim_suffix|><|fim_middle|>",
  "raw": true, "stream": false, "keep_alive": "30m",
  "options": { "num_predict": 8 }
}' > /dev/null 2>&1
