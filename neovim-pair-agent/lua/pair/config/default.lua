-- Neovim-Pair-Agent default configuration.
-- This module is a pure data table: it must not touch any `vim.*` API so that
-- it stays loadable from plain Lua (tests, docs generation).

return {
  -- Core ---------------------------------------------------------------
  enabled = true,
  auto_trigger = true,
  delay_ms = 300,
  minimum_trigger = 3,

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

  -- Analysis -----------------------------------------------------------
  analysis = {
    depth = "file", -- "buffer" | "file" | "project"
    max_lines = 2000, -- buffers larger than this are skipped
    enable_treesitter = true,
    project_markers = {
      "package.json",
      "pyproject.toml",
      "Cargo.toml",
      "go.mod",
      ".git",
    },
  },

  -- Suggestions --------------------------------------------------------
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
    },
    -- Rule ids may be disabled individually.
    disabled_rules = {},
  },

  -- UI -----------------------------------------------------------------
  ui = {
    position = "right", -- "left" | "right"
    width = 0.4, -- fraction of columns (0.1 - 1.0)
    height = 15, -- lines
    border = "rounded",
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
    },
  },

  -- LSP ----------------------------------------------------------------
  lsp = {
    enabled = true,
    publish_diagnostics = true,
    suppress_overlapping = true,
  },

  -- Telemetry (inert: no network transport is implemented) --------------
  telemetry = {
    enabled = false,
  },

  -- Diagnostics for the plugin itself (vim.log.levels.WARN).
  log_level = 3,
}
