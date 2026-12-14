-- luacheck configuration for neovim-pair-agent

std = "lua51"
cache = true

-- Neovim globals.
read_globals = {
  "vim",
}

globals = {
  "vim.g",
  "vim.o",
  "vim.bo",
  "vim.opt",
}

ignore = {
  "212", -- unused argument (common in callbacks with a fixed signature)
  "631", -- line too long (formatting is stylua's job)
}

exclude_files = {
  ".luarocks",
}

files["lua/tests/*_spec.lua"] = {
  -- Specs intentionally shadow short locals like `it`/`describe`.
  ignore = { "431", "432" },
}
