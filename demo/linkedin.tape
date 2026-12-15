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

# Pre-warm the model off camera. A recording takes minutes, so by the time the
# completion step arrives the daemon has usually evicted the model and the
# next request pays a ~16s cold load. Warming it keeps the demo honest - the
# ~2s you see is the real warm latency, not a staged number.
Hide
Type "bash demo/out/warm.sh"
Enter
Sleep 25s
Type "clear"
Enter
Show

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
# `o` auto-indents to the body level already. Typing a further indent here is
# what produced an eight-space insertion in an earlier take.
Type "o"
Sleep 800ms

# Leave insert mode BEFORE the model runs. Neovim strips a whitespace-only
# line on Escape, which changes the buffer and invalidates any suggestion
# generated while the cursor was still inside it.
Escape
Sleep 14s

# The panel shows the whole proposed block before anything is inserted.
Sleep 2s

# Apply the fix on this line. The panel still holds advisory findings that
# have no fix, so "apply what is on my line" is the gesture that matters here.
Space
Type "al"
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
