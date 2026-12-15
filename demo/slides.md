---
title: neovim-pair-agent
author: v0.2.0-dev
---

# neovim-pair-agent

A pair-programming side panel for Neovim.

- Flags problems as you type, and **applies the fix** on a keypress
- Optional **local model** completes the line at your cursor
- Optional **conversation** about the code you are looking at
- Learns which suggestions *you* accept

```
Neovim 0.10+      no mandatory dependencies      Apache-2.0
267 assertions    CI: 0.10.4 / 0.11.3 / stable / nightly
```

> Every panel, completion and number in this deck was captured from a real run
> by `demo/capture.sh`. Nothing is mocked or hand-typed.

<!-- end_slide -->

# What it is not

Worth saying before the demo, because the name over-promises.

| It does | It does not |
|---|---|
| Flag issues (5 rules, ~0.3ms) | Propose architectures |
| Apply mechanical fixes | Remember across sessions |
| Complete the current line (~105ms) | Push back on your design |
| Answer questions about the code | Replace a human pair |
| Learn your accept/reject pattern | Show inline ghost text |

It is a strong context-aware assistant. **It is not a peer.**

<!-- end_slide -->

# Scenario 1: findings

`demo/scenarios/01_findings.js` - four problems, four categories.

```
  [E] Dynamic code execution
      R005 | 80% | line 11
      return eval(input);
      -> Dynamic evaluation of input is a...

>*[W] Debug statement left in source
      R001 | 90% | line 2
      console.log("checking", user.email);
      -> Debug output tends to leak into ...

 *[W] Loose equality comparison
      R004 | 70% | line 3
      if (user == null) {
      -> Prefer === / !== to avoid type c...

  [I] TODO without an owner
      R002 | 65% | line 6
      // TODO: add rate limiting
      -> Add an owner or issue id: TODO(n...

  <CR> apply  x dismiss  j/k move  q close
```

- `*` marks a suggestion that can be **applied**; the rest navigate only
- Ranked by category: security first, then correctness, then hygiene
- The same findings appear as `vim.diagnostic` entries in the gutter

<!-- end_slide -->

# Scenario 2: applying a fix

`<leader>aa` from your code, or `<CR>` inside the panel.

```
--- before ---
function f(a, b) {
  console.log("debug", a);
  return a == b;
}
--- after applying the R004 suggestion ---
function f(a, b) {
  console.log("debug", a);
  return a === b;
}
```

- A single undoable edit: `u` restores it exactly
- Refuses to apply if the buffer changed since the suggestion was made
- R001 deletes the debug line, R004 rewrites the operator
- Rules with no safe mechanical fix never claim to have one

<!-- end_slide -->

# Scenario 3: not crying wolf

`demo/scenarios/02_false_positives.js` - every line *looks* wrong and is fine.

```javascript
return retrieval(id);          // contains the substring "eval("
return a === b;                // strict equality, not ==
// TODO(jeff): this one has an owner
return x <= 10 ? "small" : "large";   // <= is not ==
```

```
findings reported: 0
```

Each of these was a real bug at some point:

- `retrieval(` literally contains `eval(` - needed a word-boundary guard
- `<=`, `>=`, `===`, `!==` all contain a pair of `=`
- **Found while building this deck:** patterns inside *trailing comments* were
  being flagged. Now stripped quote-aware, and added to the eval corpus.

<!-- end_slide -->

# Scenario 4: knowing when to say nothing

A nearly-empty file, model enabled:

```python
x = 1
```

```
suggestions on a 5-character file: 0
```

Before the guard, an empty `.py` file produced:

```python
import React from 'react';     # ... in a Python file
```

With no context a fill-in-middle model emits whatever is statistically common.
Below 24 characters of context it is **not asked at all**, and the prompt now
carries a language hint.

<!-- end_slide -->

# Scenario 5: completion from intent

`demo/scenarios/03_completion.py` - a goal comment, then real code.

```python
# Goal: parse a CSV of orders and return totals per customer

import csv

def load_orders(path):
    with open(path) as fh:
        reader = csv.
```

```
cursor at the end of: reader = csv.
completion inserted: DictReader(fh)
```

The header comment sits inside the cursor window sent to the model, which is
why it chose `DictReader` rather than plain `reader`.

<!-- end_slide -->

# Scenario 6: conversation

`:PairChat`, streamed, with the buffer as context.

```
# pair chat

Ask about the code. `<CR>` sends, `q` closes, `<C-c>` cancels.

**you**: Why is eval(input) on line 11 dangerous?

**pair**: eval(input) is dangerous because it executes arbitrary code based on user input, which can lead to security vulnerabilities such as code injection. It's generally better to use safer alternatives like `ast.literal_eval` for safely evaluating strings that contain Python literals.

>
```

- Follow-ups retain history; `<C-c>` cancels, `<C-l>` clears
- `<leader>ax` on a finding opens a conversation about that finding
- Note it says "Python" for a JavaScript file - a 3B model, shown as-is rather
  than cherry-picked

<!-- end_slide -->

# Measured, not asserted

```
R015         1     0     0       1.00     1.00
R016         1     0     0       1.00     1.00
--------------------------------------------------
TOTAL       14     0     0       1.00     1.00

F1: 1.0000    latency p50 0.92ms  p95 27.84ms
```

| | |
|---|---|
| Rule analysis | ~0.3ms p50 |
| Completion, warm | ~105ms end to end |
| Completion, cold | pre-warmed at startup; first request gets 20s |
| Context capture | <2ms on a 2,000-line buffer |

`make eval` fails the build on any precision or recall regression, and each
fixture also declares findings that must **not** fire.

<!-- end_slide -->

# Failure conditions

Deliberately exercised, because this is where tools lose trust.

| Condition | Behaviour |
|---|---|
| ollama not running | One notification; rules keep working |
| Model times out | Cancelled, no stall, no partial edit |
| Buffer changed mid-request | Result discarded - line numbers are stale |
| Buffer changed before apply | Refuses to edit, tells you to re-run |
| Provider throws | Isolated; other providers' findings survive |
| 5,000-line file | Rules decline; model still works on the window |
| Unsupported filetype | Agent never attaches |
| Non-localhost endpoint | **Refused** unless explicitly allowed |

<!-- end_slide -->

# Privacy

| Configuration | What leaves your editor |
|---|---|
| **Default** | **Nothing.** In-process pattern matching only |
| `local_llm.enabled = true` | Cursor window to your **local** daemon |
| `allow_remote = true` | Whatever host you set. Unsupported; health flags it |

- No telemetry, no analytics, no remote logging - none exists in the code
- Feedback logging is opt-in and stores **hashed features, never source text**;
  a test writes a secret into a buffer and asserts it never reaches the log
- `:checkhealth pair` always states what is sent where

<!-- end_slide -->

# The only model worth training here

Not a code model - a **~30-coefficient logistic regression** predicting whether
*you* will accept a suggestion.

```bash
cd tools && uv run pair-ranker train
```

- Trains on CPU in seconds from your own accept/reject log
- Exported as plain JSON; scored in **pure Lua, no Python at runtime**
- Replaces hand-typed confidences (0.65 for every TODO, forever)
- **Refuses to ship a model that loses to a per-rule accept-rate baseline**

That gate blocked two bad releases: once for missing interaction terms, once
because the baseline itself was being scored unfairly in-sample.

<!-- end_slide -->

# Try it

```bash
./scripts/setup.sh --all          # tooling, model, config, verification
nvim demo/scenarios/01_findings.js
```

| Key | Action |
|---|---|
| `<leader>aj` / `<leader>ak` | Select next / previous |
| `<leader>aa` | Apply, without leaving your code |
| `<leader>ap` | Toggle the panel |
| `:PairChat <question>` | Ask about the buffer |
| `:checkhealth pair` | What is enabled, and what is sent where |

<!-- end_slide -->

# Honest status

**Works, verified, released as v0.1.0.**

Known limits, stated rather than hidden:

- Eval corpus is 5 files; there is **no completion benchmark** yet
- The interactive UI has had days, not months, of exercise
- A 3B local model will not design anything for you
- Suggestions appear in a panel, **not as inline ghost text**
- `1.0` should mean "interfaces stable and measured" - not yet true

Next: completion fixtures for `eval/`, which also unblocks the fine-tuning
ticket currently gated on having evidence.
