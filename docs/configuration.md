# Configuration

ardoise's preferences are in `$XDG_CONFIG_HOME/FromentSoftware/Ardoise/prefs` (Windows: `%APPDATA%\FromentSoftware\Ardoise\prefs`),
one `name = value` a line, set by the settings page (Ctrl+,). `--pref name=value` sets one for a run. The toolkit's own
(appearance, text, scrolling, input, delays, rendering, keys, updates, messages) are in trame's
`docs/configuration.md`. `appearance.theme` defaults to `Terminal` (neutral black and classic xterm ANSI colours, with
a neutral light version); `Ardoise` (slate and chalk) and the toolkit's built-in themes remain selectable beside it.

The shells use Rysana Mono Variable by default. Choose another monospace font in **Appearance → Text**.

| Name | Default | What it does |
|---|---|---|
| `terminal.font_size` | 14 | the size of the shells' text, in points; Ctrl+wheel zooms one pane |
| `terminal.line_height` | 1.0 | the height of a row, times the face's own |
| `terminal.scrollback` | 10000 | the lines a pane keeps above its screen (the server keeps them) |
| `terminal.cursor_blink` | true | the cursor blinks when the program asks for it |
| `terminal.ligatures` | false | the face's ligatures; off: each cell its own letter |
| `terminal.copy_on_select` | false | a selection made with the pointer goes to the clipboard at once |
| `terminal.dim_inactive` | true | the panes without the keyboard are drawn a little darker |
| `terminal.clipboard_write` | true | a program may put text on the clipboard (OSC 52); reading it is never allowed |
| `terminal.shell` | "" | the program of a new pane with its arguments (empty: the account's shell; PowerShell on Windows); the server reads it at its start |
| `sessions.resume_programs` | "" | the programs that may start again after the server restarts (OSC 7577), one name a line; none by default |
| `sessions.sidebar` | true | the side panel: this computer and each other one (Rex's host list), with its sessions |
| `ssh.transport` | internal | use Ardoise's built-in SSH client (`internal`) or the system `ssh` command (`system`) |
| `window.width` | 1100 | the window's width at its first start |
| `window.height` | 700 | the window's height at its first start |
