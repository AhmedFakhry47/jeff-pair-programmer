# vhs tape: a real session against the installed config and local model.
#
# Two scenes:
#   1. Code that already exists - Jeff finds the smells and warns about them.
#   2. Code being written line by line - completions, with the suggestion
#      list navigated rather than blindly accepted.
#
#   ./demo/record.sh
#
# Copilot is disabled for the recording (g:loaded_copilot). It attaches as an
# LSP client and its name sits in the statusline, which is confusing in a demo
# of a different tool.

Output demo/out/pair-demo.mp4
Output demo/out/pair-demo.gif

Require nvim

Set Shell "bash"
Set FontFamily "JetBrainsMono Nerd Font"
Set FontSize 14
Set Width 1800
Set Height 1000
Set Padding 22
Set Theme "Catppuccin Mocha"
Set TypingSpeed 50ms
Set WindowBar Colorful
Set WindowBarSize 34
Set BorderRadius 10

# Pre-warm the model off camera: a recording takes minutes, and an idle daemon
# evicts the model, so the next request would pay a ~16s cold load. The latency
# on camera is warm latency.
Hide
Type "bash demo/warm.sh"
Enter
Sleep 25s
Type "clear"
Enter
Show

# =====================================================================
# SCENE 1 - inherited code. What is wrong with it?
# =====================================================================

Type "# Scene 1: a file nobody has read in two years."
Enter
Sleep 2s

Type "nvim --cmd 'let g:loaded_copilot = 1' demo/out/smells.py"
Enter
Sleep 7s

# Findings arrive on their own, no command required.
Sleep 4s

# Walk the list. The marker moves; each entry names the measurement it made.
Space
Type "aj"
Sleep 2500ms
Space
Type "aj"
Sleep 2500ms
Space
Type "aj"
Sleep 2500ms
Space
Type "aj"
Sleep 2500ms

# Back up one - the list is navigable in both directions.
Space
Type "ak"
Sleep 3s

# Fix one specific line.
Type ":17"
Enter
Sleep 1500ms
Space
Type "al"
Sleep 3s

# Then every remaining mechanical fix, as one undo step.
Type ":PairApplyAll"
Enter
Sleep 4s

# The advisory findings stay: "7 parameters" has no mechanical repair.
Sleep 3s

Type ":qa!"
Enter
Sleep 2s

# =====================================================================
# SCENE 2 - new code, written a line at a time
# =====================================================================

Type "clear"
Enter
Sleep 500ms
Type "# Scene 2: writing a new function, line by line."
Enter
Sleep 2s

Type "nvim --cmd 'let g:loaded_copilot = 1' demo/out/build.py"
Enter
Sleep 7s

# Start the body. `o` auto-indents to the right level already.
Type "G"
Sleep 500ms
Type "o"
Sleep 800ms
Escape
Sleep 12s

# The panel previews every line before anything is inserted.
Sleep 2s

# Apply what is on this line.
Space
Type "al"
Sleep 4s

# Keep going: another line, another completion.
Type "o"
Sleep 800ms
Escape
Sleep 12s
Space
Type "al"
Sleep 4s

# Save and prove the result is valid Python.
Escape
Type ":w"
Enter
Sleep 1s
Type ":!./demo/check.sh build"
Enter
Sleep 4s

Type ":qa!"
Enter
Sleep 2s
