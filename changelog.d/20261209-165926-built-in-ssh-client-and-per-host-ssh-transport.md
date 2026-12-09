type: Added

**Built-in SSH client and per-host SSH transport.** Remote Rex connections over SSH now use Ardoise's built-in pure-Formula SSHv2 client (`std:net/ssh`) by default on Linux and Windows, multiplexing control and terminal streams over one connection without spawning `ssh` or binding local ports. You can switch between Built-in and System SSH globally in Settings (`ssh.transport`) or per computer in the Add a computer dialog and host context menu.
