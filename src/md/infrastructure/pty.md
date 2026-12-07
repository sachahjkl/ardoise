# The pseudo-terminal (trame:pty)

`src/pty` starts a program in a pseudo-terminal and gives its bytes to one reader. It emulates nothing: what the bytes
mean is `trame:vt`'s.

## Decisions

- **Linux: posix_spawn with a new session, never fork.** The server has threads; a fork copies the memory while another
  thread may hold a lock that the child then needs. glibc's posix_spawn applies POSIX_SPAWN_SETSID before its file
  actions, so the child is a session leader when it opens the terminal's other end, and that first open (without
  O_NOCTTY) makes it the controlling terminal: what forkpty does with setsid and TIOCSCTTY, without a fork.
- **ptsname_r, not ptsname.** ptsname's buffer is shared: two starts at once (two panes, two tests) each opened the
  other's terminal, and their programs read and wrote the wrong pane. The test of ten megabytes found it.
- **The master is close-on-exec.** A pane's terminal end must not leak into the next pane's shell: that shell would
  keep the first one's terminal alive after its program ends.
- **read polls a wake pipe.** Closing a descriptor does not wake a thread blocked in read on Linux; interrupt writes to
  the pipe, and the reader stops at once.
- **Windows: the system's ConPTY only.** The owner's decision: nothing beside the program. ConPTY rewrites the stream
  (it is a console in between): what it filters is what Windows' terminals lose. Its output pipe stays open after the
  program ends, so a small thread waits for the process and closes the console, which ends the reader's read.
- **The foreground program.** Linux: the terminal's foreground process group (tcgetpgrp) and /proc. Windows: the deepest
  process under the shell, the console's host left out. A tab's title and "what runs here" come from it.

## Refused

- **forkpty.** A fork in a process with threads (above).
- **OpenConsole.exe and conpty.dll beside the program.** The owner refused files beside the program.

## Tests

`pty_test_linux.odin`: a program's output and exit code, the size read by `stty size` after a resize, ten megabytes
arrive whole, interrupt stops a read, the foreground program is named, the environment. `pty_test_windows.odin`: the
output and the code through ConPTY, the quoting of a command line. `drain_test.odin` (opt-in, `PTY_DRAIN_TIMING`):
the raw drain, the reference of the throughput budget.

## Measured

| Measure | Linux (reference machine) |
|---|---|
| Raw drain, 1 GiB of 80-byte lines, 64 KiB reads | 51 MiB/s, a machine under a load of 47 on 16 threads (to measure again at rest) |
