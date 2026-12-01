package rex

// Where a Rex server is, as `rex -S` takes it, and the WebSocket to it. A local server (a Unix socket, a named pipe)
// gets Ardoise's own framing over its transport; a server on the network gets gt:http's WebSocket, whose TCP, TLS
// and proxy are the system's (src/md/features/hosts.md).

import "base:runtime"
import "core:fmt"
import "core:strings"
import "core:time"
import http "gt:http"

// The URL of a network endpoint with `path` (such as /api/control), or "" for a local one: none (the default server), a
// path, unix://, or a named pipe. A name with a port is ws://; a name with none is wss:// (a server's Tailscale HTTPS).
endpoint_url :: proc(endpoint, path: string, allocator := context.temp_allocator) -> string {
	e := strings.trim_space(endpoint)
	base: string
	switch {
	case e == "", strings.has_prefix(e, "unix://"), strings.has_prefix(e, "/"), strings.has_prefix(e, "\\"), strings.has_prefix(e, "npipe:"):
		return ""
	case strings.has_prefix(e, "ws://"), strings.has_prefix(e, "wss://"):
		base = e
	case strings.has_prefix(e, "http://"):
		base = strings.concatenate({"ws://", e[len("http://"):]}, context.temp_allocator)
	case strings.has_prefix(e, "https://"):
		base = strings.concatenate({"wss://", e[len("https://"):]}, context.temp_allocator)
	case has_port(e):
		base = strings.concatenate({"ws://", e}, context.temp_allocator)
	case:
		base = strings.concatenate({"wss://", e}, context.temp_allocator)
	}
	return strings.concatenate({strings.trim_right(base, "/"), path}, allocator)
}

// Whether "name:port" ends with a port (an IPv6 literal is in brackets: [::1]:7297).
@(private = "file")
has_port :: proc(e: string) -> bool {
	i := strings.last_index_byte(e, ':')
	if i < 0 || i == len(e) - 1 || strings.contains_rune(e, '/') { return false }
	if strings.count(e, ":") > 1 && !strings.has_prefix(e, "[") { return false }
	for c in e[i + 1:] { if c < '0' || c > '9' { return false } }
	return true
}

// A WebSocket to `path` of the server at `endpoint`, with `subprotocol`. `autostart`: a missing personal local server
// is started.
ws_connect_endpoint :: proc(endpoint, path, subprotocol: string, autostart := false) -> (ws: ^WS, why: string) {
	url := endpoint_url(endpoint, path)
	if url == "" {
		tr, dwhy := dial_endpoint(endpoint, autostart)
		if tr == nil { return nil, dwhy }
		return ws_open(tr, "rex", path, subprotocol)
	}
	headers := []http.Header{{"Sec-WebSocket-Protocol", subprotocol}}
	s, err := http.ws_connect(url, {headers = headers, connect_timeout = 5 * time.Second, timeout = 10 * time.Second, max_bytes = 32 << 20})
	if err != .None { return nil, fmt.tprintf("cannot reach %s: %s", url, http.error_text(err)) }
	ws = new(WS, runtime.heap_allocator())
	ws.net = s
	return ws, ""
}
