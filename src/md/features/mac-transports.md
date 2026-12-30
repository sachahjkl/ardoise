# Rex transports on macOS

Use the endpoint the connection worker receives. Startup owns local discovery. An SSH process requires an explicit
`ssh://[user@]host[/absolute/socket]` endpoint. A bare name neither guesses a remote service nor starts SSH.
A host and port select plain WebSocket, except a tailnet address with a port requires an explicit scheme.
An explicit `wss://` or `https://` endpoint never falls back to plaintext. Ordered saved endpoints are separate choices.

Use Trame's WebSocket client for WSS. Network.framework verifies the host with system trust. Require the exact Rex
subprotocol for each control or data upgrade. Bound the wait for Rex's first message separately from Trame's HTTP
upgrade. After the handshake, the idle reader waits for messages or shutdown.
Close the transport before joining the control sender. Closing wakes pending writes and completes pending replies.
The Unix test peer sends a partial frame to keep the reader busy. After the pong, the client sends one more request.
The peer must read that request and leave it unanswered before checking for EOF. This separates a successful send
from the callback that reports the local close.

Use `/usr/bin/ssh` for explicit SSH endpoints. An owned child forwards a socket in a private temporary directory to
Rex's remote Unix socket. The control connection owns the forward; pane streams reuse its local address.
Require a host already in the default known-hosts files. Use the user's agent and default identities without prompting.
Do not read SSH configuration: directives such as `Match exec` can run commands before the connection, and proxy
and multiplexing options can change the destination or leave a child behind. SSH aliases, jump hosts and custom
identity rules require a separately managed forward and a Unix socket endpoint. The built-in SSH client is unavailable
on macOS. An explicit built-in override fails with a reason.

The worker starts no remote command. It bounds startup, stops on cancellation and reaps the child on all exit paths.
The socket's existence only signals that OpenSSH bound the forward. The HTTP upgrade and Rex welcome still decide
whether there is a usable server.
