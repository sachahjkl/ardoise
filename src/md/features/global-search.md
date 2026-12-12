# Terminal search and command history

A window only streams the displayed session. Search asks each connected Rex server for text by session and block ID.
This includes inactive panes without taking ownership, changing focus or attaching a new stream.
Rex formats a snapshot. Follow its blob ID by byte offset and keep overlap across pages so a match can cross a boundary.
Limit work in flight and keep a bounded set of excerpts. A new query discards old answers.
Choosing a result resolves its host and full Rex IDs again. A closed pane must not redirect a jump to another pane.

Rex exposes text, not shell history. Record OSC 133 commands observed on the stream, in memory per block.
Prefer the shell's command. Otherwise read cells marked as input at the output boundary.
Never record keystrokes or guess commands from prompt punctuation. Neither distinguishes passwords from commands.
Take the reported folder at command start. Only show elapsed time and exit status when the corresponding marks arrived.
History and copy use the focused pane. Choosing a command copies it without executing it.
The stream reader takes the connection lock to record a command. Release that lock before joining any reader at shutdown.
