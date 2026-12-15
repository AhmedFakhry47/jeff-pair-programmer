# vhs tape: records a real session against the user's own Neovim config.
#
# Not a mock-up. This drives the installed plugin, the installed local model
# and the real keymaps, in a real terminal.
#
#   vhs demo/linkedin.tape
#
# Outputs demo/out/pair-demo.mp4 and demo/out/pair-demo.gif

Output demo/out/pair-demo.mp4
Output demo/out/pair-demo.gif

Require nvim

Set Shell "bash"
Set FontFamily "JetBrainsMono Nerd Font"
Set FontSize 15
Set Width 1600
Set Height 1000
Set Padding 24
Set Theme "Catppuccin Mocha"
Set TypingSpeed 55ms
Set WindowBar Colorful
Set WindowBarSize 36
Set BorderRadius 10

# ---------------------------------------------------------------- the file
Type "cat demo/out/demo.py"
Enter
Sleep 3s

# ---------------------------------------------------------------- open it
Type "nvim demo/out/demo.py"
Enter
Sleep 6s

# Findings appear on their own - no command needed.
Sleep 4s

# ---------------------------------------------------------------- read them
Escape
Type ":PairAnalyze"
Enter
Sleep 3s

# ------------------------------------------- fix one specific line (line 17)
Type ":17"
Enter
Sleep 1500ms
Space
Type "al"
Sleep 3s

# ------------------------------------------- then everything else in one step
Type ":PairApplyAll"
Enter
Sleep 4s

# ---------------------------------------------------------------- the model
Type "G"
Sleep 500ms
Type "o"
Sleep 300ms
Type "    "
Sleep 8s

# The panel shows the whole proposed block before anything is inserted.
Escape
Sleep 3s

# Apply it.
Space
Type "aa"
Sleep 4s

# ---------------------------------------------------------------- it compiles
Escape
Type ":w"
Enter
Sleep 1s
Type ":!./demo/out/check.sh"
Enter
Sleep 4s

Type ":qa!"
Enter
Sleep 2s
