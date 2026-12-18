-- Neovim-Pair-Agent default configuration.
-- This module is a pure data table: it must not touch any `vim.*` API so that
-- it stays loadable from plain Lua (tests, docs generation).

return {
  -- Core ---------------------------------------------------------------
  enabled = true,
  auto_trigger = true,
  delay_ms = 300,

  -- Filetypes the agent attaches to. Strings, not identifiers.
  filetypes = {
    "javascript",
    "javascriptreact",
    "typescript",
    "typescriptreact",
    "python",
    "go",
    "rust",
    "ruby",
    "java",
    "lua",
  },

  -- Suggestion sources, in priority order (ISS-014).
  providers = { "rules" },
  provider_timeout_ms = 1000,

  -- Analysis -----------------------------------------------------------
  analysis = {
    depth = "file", -- "buffer" | "file" | "project"
    max_lines = 2000, -- buffers larger than this are skipped by the rules provider
    -- Cursor-centred window used for prompt construction (ISS-016).
    window_before = 80,
    window_after = 40,
    enable_treesitter = true,
    project_markers = {
      "package.json",
      "pyproject.toml",
      "Cargo.toml",
      "go.mod",
      ".git",
    },
  },

  -- Structural rules (ISS-027). Each reports the measurement, so these are
  -- thresholds for *reporting*, not claims about what is correct.
  structural = {
    enabled = true,
    max_function_lines = 60,
    max_params = 5,
    max_depth = 4,
    max_complexity = 10,
  },

  -- Suggestions --------------------------------------------------------
  -- Apply mechanical fixes without being asked (ISS-038).
  --
  -- Off by default: editing someone's buffer unprompted is a big thing to do
  -- quietly. on_save is the familiar shape - the same contract as
  -- format-on-save - and nothing is ever applied while you are typing, where
  -- the cursor would jump out from under you.
  auto_apply = {
    on_save = false,
    -- Only fixes we are confident in. R001 (0.9) and R004 (0.75) qualify;
    -- anything speculative does not.
    min_confidence = 0.75,
    -- nil means "any rule with a fix". A list restricts it, e.g. { "R001" }.
    rules = nil,
  },

  suggestions = {
    max_count = 5,
    minimum_confidence = 0.5,
    -- Lower number == higher priority.
    priority = {
      critical = 1,
      security = 2,
      performance = 3,
      best_practices = 4,
      style = 5,
      completion = 6,
    },
    -- Rule ids may be disabled individually, e.g. { "R010", "R015" }.
    disabled_rules = {},
  },

  -- Local model provider (ISS-015). Opt-in: nothing contacts any endpoint
  -- until `enabled = true`.
  local_llm = {
    enabled = false,
    endpoint = "http://localhost:11434",
    model = "qwen2.5-coder:3b",
    -- Warm latency on an M4 is ~190ms; 1s leaves headroom without stalling.
    timeout_ms = 1000,
    -- The FIRST request after startup may have to wait for the model to load
    -- (~16s for a 3B on an M4). Prewarm covers most of it, but a request can
    -- still race it, so the first deadline is generous and later ones are not.
    cold_timeout_ms = 20000,
    keep_alive = "10m", -- keep the model resident; cold load is ~16s
    -- Only the first line is ever applied, so ask for one line. Measured on
    -- an M4 with qwen2.5-coder:3b: stopping at the newline costs ~130ms and
    -- returns exactly the applied line; generating 64 tokens costs ~1.6s and
    -- the extra tokens are discarded. Latency tracks tokens generated
    -- (~50 tok/s), not request overhead.
    max_tokens = 24,
    -- Multi-line completions: the model writes a block instead of one line.
    -- Off by default because latency tracks tokens generated (~130ms for one
    -- line vs ~1.6s for 64 tokens).
    multiline = false,
    -- Multi-line costs ~1.2s and single-line 26-71ms. A word takes 200-300ms
    -- to type, so a block cannot be produced per keystroke and would be the
    -- wrong answer mid-word anyway. While typing: one line. On leaving insert
    -- mode or an explicit :PairAnalyze: the block, if multiline is on.
    multiline_while_typing = false,
    multiline_max_tokens = 96,
    -- Multi-line generation measured at 1.8-2.3s for 96 tokens on an M4, so it
    -- needs its own deadline; reusing the single-line one guarantees a timeout
    -- on every request.
    multiline_timeout_ms = 6000,
    -- Include a one-line summary of the file's functions in the prompt, so the
    -- model can call them by name instead of inventing helpers.
    include_graph = true,
    max_prompt_tokens = 1024,
    -- Below this many non-whitespace characters around the cursor there is not
    -- enough context to complete from, and the model invents something
    -- plausible-but-wrong (famously, JavaScript in an empty .py file).
    min_context_chars = 24,
    temperature = 0.1,
    stop = { "<|fim_prefix|>", "<|fim_suffix|>", "<|fim_middle|>", "<|endoftext|>", "\n" },
    -- Multi-line mode drops the newline stop, so without these the model keeps
    -- generating to the token limit and we throw away whatever ran past the
    -- end of the block. Measured on an M4: 80 tokens generated, 7 of 15 lines
    -- kept, 2039ms. With these it stops itself at 40 tokens and 1053ms, and
    -- every line is kept. Paying to generate text we discard is the single
    -- largest avoidable cost in multi-line completion.
    block_end_stop = {
      python = { "\n\n\n", "\ndef ", "\nclass ", "\nif __name__", "\n@" },
      lua = { "\n\n\n", "\nfunction ", "\nlocal function " },
      javascript = { "\n\n\n", "\nfunction ", "\nclass ", "\nexport " },
      typescript = { "\n\n\n", "\nfunction ", "\nclass ", "\nexport " },
      _default = { "\n\n\n" },
    },
    -- Not a calibrated probability - a placeholder until ISS-018 learns one.
    assumed_confidence = 0.6,
    -- Sending buffer content off-machine is refused unless this is set.
    allow_remote = false,
  },

  -- Conversation (ISS-024). Uses the local_llm endpoint and inherits its
  -- privacy restrictions; `model` defaults to local_llm.model.
  chat = {
    model = nil,
    width = 0.4,
    temperature = 0.3, -- a little more latitude than completion
    max_tokens = 512,
    max_history_tokens = 3072,
    timeout_ms = 60000, -- a long answer legitimately takes many seconds
  },

  -- Feedback log (ISS-017). Opt-in, local file only, hashed features - never
  -- source text. Feeds the acceptance ranker (ISS-018).
  feedback = {
    enabled = false,
    path = nil, -- defaults to stdpath("data")/pair/feedback.jsonl
    max_bytes = 2 * 1024 * 1024,
  },

  -- Acceptance ranker (ISS-018). Absent model -> hand-written confidences.
  ranker = {
    enabled = true,
    path = nil, -- defaults to stdpath("data")/pair/ranker.json
  },

  -- UI -----------------------------------------------------------------
  ui = {
    position = "right", -- "left" | "right"
    width = 0.4, -- fraction of columns (0.1 - 1.0)
    height = 15, -- lines
    -- "ascii" (default) uses only characters every font has. "unicode" uses
    -- nicer separators, but a font without them renders "?" instead - which is
    -- worse than a plain hyphen. Set "unicode" if you run a Nerd Font.
    glyphs = "ascii",
    -- ISS-036: "single" is one list of everything; "split" separates what the
    -- model proposes from what is wrong with the code you already have. They
    -- are different kinds of thing and ranking them against each other is
    -- meaningless.
    layout = "single",
    -- Split layout: rows for the top pane. The bottom one fills what is left
    -- unless quality_height is set.
    suggestion_height = 8,
    quality_height = nil,
    -- ISS-032: show the completion where the cursor is, not only in the panel.
    ghost = {
      enabled = true,
      -- <Tab> is contested - nvim-cmp, blink.cmp and friends all want it. An
      -- existing mapping is reported rather than silently replaced; set this
      -- to another key, or false to opt out of the keymap entirely.
      accept_key = "<Tab>",
      -- ISS-035: take one line at a time. A 3B model is often right for the
      -- first lines and wrong after; all-or-nothing wastes the good part.
      accept_line_key = "<C-l>",
      -- ISS-037: walk the proposed block and take everything down to the
      -- highlighted line. Alt-arrows because plain arrows are how you move
      -- the cursor, and stealing those in insert mode would be hostile.
      next_line_key = "<M-Down>",
      prev_line_key = "<M-Up>",
      selected_highlight = "CursorLine",
      highlight = "Comment",
    },
    -- How many lines of a multi-line completion to preview in the panel.
    -- Without this you cannot see what applying would insert.
    preview_lines = 10,
    border = "single",
    auto_open = true, -- open the panel when suggestions arrive
    winblend = 0,
  },

  -- Keymaps. Set any entry to `false` to skip it.
  -- Navigation keys are buffer-local to the suggestion panel, so plain
  -- `j`/`k` are safe here and never shadow normal-mode motions.
  keymaps = {
    panel = {
      accept = "<CR>",
      reject = "x",
      next = "j",
      prev = "k",
      close = "q",
    },
    global = {
      toggle = "<leader>ap",
      explain = "<leader>ax",
      ignore = "<leader>ai",
      -- Act on the selected suggestion WITHOUT leaving your code.
      apply = "<leader>aa",
      -- ISS-028: scoped applies. Not bare motions (ISS-003).
      apply_current = "<leader>al",
      -- ISS-033: the panel's own keymaps need a way in.
      focus = "<leader>af",
      -- Straight to the code-quality pane in the split layout.
      focus_quality = "<leader>aq",
      apply_all = "<leader>aA",
      next = "<leader>aj",
      prev = "<leader>ak",
    },
  },

  -- LSP ----------------------------------------------------------------
  lsp = {
    enabled = true,
    publish_diagnostics = true,
    suppress_overlapping = true,
  },
}
