# Terminal interactions

The grid knows the visible cells. The window knows the host, working directory, clipboard and launch policy.
Keep explicit OSC 8 links ahead of inferred links. Never pass terminal output to a command interpreter.
Resolve relative paths only against a known local pane directory. Encode the absolute path for the VS Code file handler.
Keep numeric line and column suffixes separate from the path. Remote paths are copy targets only.

Quick selection takes a snapshot of visible targets on request. Letters stay bound to the displayed values as output arrives.
A letter copies. Shift with the letter opens a link or file. Escape cancels. Consume the matching text event too.

Count line feeds on the stream thread. Scrollback size alone stops growing when history fills.
The bottom button displays the difference since the pane left the bottom. Soft wraps do not count as new lines.

Without bracketed paste, even a final return can execute a command. Preview a bounded excerpt and keep the original
bytes for explicit confirmation in the same pane. Enter cancels. Clipboard replies and text drops share this rule.

Each window requests text through Trame's paste state. On Windows, Trame reads it on its clipboard worker because
the clipboard owner can delay the read. The window accepts the reply only if the original pane has focus when it arrives.

Main, detached tab and detached session windows register as drop targets, including offscreen test windows.
Each drag event names its offer. A drop uses and releases that offer even if another drag has entered before the
window processes the events. Hover uses Trame's file type query because Linux can defer file data until the drop.
Take the completed file batch by offer identifier. A worker owns the batch and prepares the quoted paths and paste
bytes. The frame only checks the destination and transfers the selected bytes to the existing terminal write queue.
Keep file drops, text drops and clipboard pastes in arrival order within each window. A confirmation holds that order
until the person answers. Recheck the window, connection and pane before delivery. A change discards the old paste;
it never redirects it to the pane that now has focus.

On macOS, the native target accepts file URLs with the Copy effect only. Finder open events and internal tab drags
use their existing paths.
