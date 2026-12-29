# macOS client

Trame owns the AppKit window, native menus and Metal presentation. The default title row is unified with the window.
Trame places the traffic lights and reserves their space. The sidebar search stays below the unified row so the
traffic lights do not reduce its width. The System title bar preference keeps the native title bar separate.
Close Window and Quit disconnect the client. Rex keeps its sessions. Each launch opens its own window until Trame
can forward a launch to a running instance on macOS.

The native menu and the fallback button use Ardoise's action registry for labels, state and dispatch.
Hide the fallback button only after Trame accepts the model. Publish outside the frame build and dispatch on
the main window's input path. AppKit owns the standard application, window and editing items.
Pane zoom uses Command-Option-Z because the native Edit menu sends Command-Shift-Z for Redo.
Trame reads the current Ardoise keymap for native equivalents, including custom bindings. If AppKit owns the
shortcut or cannot represent it, the menu item stays clickable and the binding stays in the interface.
Recheck action state before dispatch because it can change after AppKit queues a command. Creating a session,
tab or split requires a ready Rex connection. A fresh profile can still open Add a computer from the File menu.
Rex commands enter the existing sender queue. The sender creates idempotency keys so menu dispatch does not
request system randomness on the interface thread.

Trame sets Ctrl for both Command and Control and marks Command with `Event.super`. With terminal focus, Command
belongs to the application or its native menus. Physical Control belongs to the terminal. The native Edit menu
uses the same Command path as keyboard events. Text fields retain Trame's normal editing behavior.

Ardoise uses the same Rex control and data protocols as on Linux and Windows. An explicit Unix socket path or
plain TCP endpoint identifies a running Rex server. The client never starts Rex or creates a shell at startup on
macOS. Rex still decides which requests the connected user can perform.

Trame removes the LaunchServices process serial number before setup and option handling.
The server override and early commands then use the same path as terminal launches.

A Finder launch without a server override opens the saved server list. If no server is connected, the window
offers Add a computer and explains that it needs a running Rex server. A new address belongs to this Mac's
saved list. A worker validates and saves it, then starts the same connection and retry cycle as for saved hosts.
The dialog offers an absolute Unix socket path, `unix://`, `ws://`, or a host and port that resolve to plain WebSocket.
Reject endpoints that require secure WebSocket or direct SSH before saving them. A Unix socket path must fit
the system socket address. The dialog keeps the existing space-separated endpoint list for ordered fallback.

The first-window test submits through the visible field and button. An edit clears the previous validation
message and moves the button. Wait for the new layout before resolving the click position. A visible button
in the preceding layout can still carry its old coordinates.

Headless windows can reopen on a test thread that has already drawn a frame. They render to an offscreen Metal
target without a software device. The headless startup path skips the installed app's filesystem setup and
AppKit startup worker.

Use the system resolver and socket ABI on the connection workers. Bound the socket connect and the handshake.
System name resolution has its own timeout. Idle sessions stay attached until the peer closes the stream or the
client disconnects.

Trame's Darwin HTTP backend does not expose a WebSocket client. Secure WebSocket support needs a cancellable client
with platform trust, Rex subprotocol negotiation, text and binary messages, and concurrent send and receive.
Direct SSH needs supported Darwin authentication and stream-local channel transport. Local discovery and startup
need a Rex-defined endpoint and lifecycle on macOS. Ardoise does not guess any of these contracts.

The pinned standard library exposes Darwin socket calls. A reusable transport would also need a deadline for
outbound TCP and Unix socket connections, OS hostname resolution, and a shutdown that wakes a blocked reader.
