# Personal Rex discovery on macOS

An explicit `-S` takes priority over `REX_SERVER`. Keep both verbatim. With neither, the local connection worker
can ask an installed Rex CLI for the running personal server. Finder startup opens the window without waiting
for discovery. If discovery fails, the local host stays offline and saved or explicit endpoints remain usable.

The worker uses [Rex's status command](https://www.superlogical.com/rex/docs/reference/cli#rex-server-status):
`rex --autostart=false --timeout 2s server status --json`. The CLI knows its server's runtime directory.
Ardoise does not infer a socket path from the home directory, launchd, or another platform's conventions.
The helper runs without a shell or standard input. For each helper, the worker limits stdout and applies one
deadline to stdout and the exit status. On shutdown it checks cancellation during both waits.
On failure or cancellation it stops its own helper and releases the process handle for reaping.

The CLI guide [documents `REX_BIN_DIR` and `PATH`](https://www.superlogical.com/rex/docs/automate/cli#path).
Try `REX_BIN_DIR`, absolute `PATH` entries in order, and then the official `/Applications/Rex.app` server helper.
A candidate wins only if its status command reports a private socket. A failed command or unusable report
does not hide a later candidate. Try each canonical executable once per discovery.
The helper path is private to the bundle layout. Do not execute the graphical client or search unverified apps.
Require a Mach-O executable. Check the real path's owner and POSIX mode before spawning it.
This trusts the user's selected installation. It does not authenticate a publisher signature.
The CLI reference acknowledges standalone installations on macOS but gives no standalone install procedure.
The official bundle download currently requires macOS 15 or later. Ardoise's explicit endpoints remain usable
on macOS 13 and 14 without that bundle.

The installed proof uses the real bundle helper with an explicit private address and autostart off. It checks the
same status parser as discovery. Headless tests cover implicit discovery without letting the real CLI select a default server.
The installed proof opens its terminal in Rex before launching Ardoise. Headless navigation tests also start
with one live shell in the private Rex server. Seed that shell before attaching Ardoise so the tests do not depend
on the client's platform-specific first-session policy. Leave the fixture empty for a launch that requests a folder.

Rex reports Unix endpoints as URLs. Decode the path once, after checking that the authority is empty.
Refuse malformed escapes, NUL, query strings, fragments, and escapes that insert a path separator.
A bare absolute path in status, `-S`, or `REX_SERVER` keeps its literal bytes.
The same decoded path must fit Darwin's `sockaddr_un`, pass the private socket owner check, and reach the dialer.
An SSH, network, shared, or unavailable server is not an implicit candidate.
A Rex welcome still establishes whether the socket is serving the Rex protocol. Control and data streams use
the same endpoint for that connection. None of these steps starts Rex or creates a session.
