#+build linux
package rex

import "base:runtime"
import "core:encoding/json"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:sync"
import "core:testing"
import "core:time"

// A Rex server of the test's own, in a folder of its own, with a plain sh and no file of the person's. ok = false only
// when rex is not installed (a CI runner); a rex that is there and does not answer fails the test.
@(private = "file")
own_server :: proc(t: ^testing.T, tcp_port := 0) -> (sock, dir: string, child: os.Process, ok: bool) {
	tmp := os.get_env("TMPDIR", context.temp_allocator)
	dir = fmt.tprintf("%s/ardoise-rex-test-%d-%d", tmp != "" ? tmp : "/tmp", os.get_pid(), tcp_port)
	_ = os.remove_all(dir)
	if os.make_directory_all(dir) != nil { return }
	sock = fmt.tprintf("%s/rex.sock", dir)
	env := make([dynamic]string, context.temp_allocator)
	all, _ := os.environ(context.temp_allocator)
	for kv in all {
		if strings.has_prefix(kv, "HOME=") || strings.has_prefix(kv, "XDG_CONFIG_HOME=") || strings.has_prefix(kv, "SHELL=") || strings.has_prefix(kv, "REX_") { continue }
		append(&env, kv)
	}
	append(&env, fmt.tprintf("HOME=%s", dir), fmt.tprintf("XDG_CONFIG_HOME=%s/config", dir), "SHELL=/bin/sh")
	command := make([dynamic]string, context.temp_allocator)
	append(&command, "rex", "server", "run", "--listen", fmt.tprintf("unix://%s", sock), "--state-dir", dir,
		"--config", fmt.tprintf("%s/init.lua", dir), "--restore=false")
	if tcp_port != 0 { append(&command, "--extra-listen", fmt.tprintf("http://127.0.0.1:%d", tcp_port), "--allow-anonymous") }
	p, err := os.process_start({command = command[:], env = env[:]})
	if err != nil { return }
	child = p
	began := time.tick_now()
	for time.tick_since(began) < 8 * time.Second {
		if os.exists(sock) { ok = true; return }
		time.sleep(15 * time.Millisecond)
	}
	_ = os.process_kill(child)
	_, _ = os.process_wait(child)
	testing.fail_now(t, "rex is installed but its test server did not start")
}

// Live protocol test against a Rex server of its own, over its Unix socket.
@(test)
live_rex_session_and_terminal_stream :: proc(t: ^testing.T) {
	sock, dir, child, has := own_server(t)
	if !has { return }
	defer {
		_ = os.process_kill(child)
		_, _ = os.process_wait(child)
		_ = os.remove_all(dir)
	}
	session_and_stream(t, sock)
}

// The same over TCP (a host on the network: host:port is ws://, through gt:http).
@(test)
live_rex_over_tcp :: proc(t: ^testing.T) {
	port := 20000 + os.get_pid() % 20000
	_, dir, child, has := own_server(t, port)
	if !has { return }
	defer {
		_ = os.process_kill(child)
		_, _ = os.process_wait(child)
		_ = os.remove_all(dir)
	}
	endpoint := fmt.tprintf("127.0.0.1:%d", port)
	// (the TCP listener comes up beside the socket: a few tries)
	began := time.tick_now()
	for time.tick_since(began) < 5 * time.Second {
		if c, why := control_connect(endpoint, "probe", "0", {}, autostart = false); why == "" { control_destroy(c); break }
		time.sleep(20 * time.Millisecond)
	}
	session_and_stream(t, endpoint)
}

@(private = "file")
session_and_stream :: proc(t: ^testing.T, sock: string) {

	c, why := control_connect(sock, "ardoise-test", "0.2.0", {}, autostart = false)
	if !testing.expectf(t, why == "", "control_connect failed: %s", why) { return }
	defer control_destroy(c)

	// 1. Create a temporary session with one shell block
	res, ec, em := control_call_wait(c, "session.create", `{"label":"ardoise-unit-test","initial_windows":[{"layout":{"block":{"flavor":"com.superlogical.terminal.shell"}}}]}`, allocator = context.temp_allocator)
	if !testing.expectf(t, ec == "", "session.create failed: %s (%s)", ec, em) { return }
	cv, cerr := json.parse_string(res, parse_integers = true, allocator = context.temp_allocator)
	if !testing.expect(t, cerr == nil, "parse create response") { return }
	sid := strings.clone(jstr(cv, "session_id"), context.temp_allocator)
	defer { _, _, _ = control_call_wait(c, "session.destroy", fmt.tprintf(`{{"session_id":%s}}`, json_quote(sid)), allocator = context.temp_allocator) }

	wins, _ := jfield(cv, "initial_windows").(json.Array)
	if !testing.expect(t, len(wins) == 1, "one initial window") { return }
	bids, _ := jfield(wins[0], "block_ids").(json.Array)
	if !testing.expect(t, len(bids) == 1, "one initial block") { return }
	bid := strings.clone(bids[0].(json.String), context.temp_allocator)

	// 2. Attach + rename the session + request terminal data ticket
	_, aec, aem := control_call_wait(c, "session.attach", fmt.tprintf(`{{"session_id":%s}}`, json_quote(sid)), allocator = context.temp_allocator)
	if !testing.expectf(t, aec == "", "session.attach failed: %s (%s)", aec, aem) { return }

	_, rec, rem := control_call_wait(c, "session.set_label", fmt.tprintf(`{{"session_id":%s,"label":"ardoise-renamed"}}`, json_quote(sid)), allocator = context.temp_allocator)
	testing.expectf(t, rec == "", "session.set_label failed: %s (%s)", rec, rem)

	dres, dec, dem := control_call_wait(c, "data.connect", fmt.tprintf(`{{"session_id":%s,"block_id":%s,"data_ref_id":"terminal","subprotocol":"rex.data.terminal.v1"}}`, json_quote(sid), json_quote(bid)), allocator = context.temp_allocator)
	if !testing.expectf(t, dec == "", "data.connect failed: %s (%s)", dec, dem) { return }
	dv, _ := json.parse_string(dres, parse_integers = true, allocator = context.temp_allocator)
	ticket := strings.clone(jstr(dv, "ticket"), context.temp_allocator)

	// 4. Open rex.data.terminal.v1 stream, receive GHOSTSNP snapshot + initial resize, then write a command and observe echo
	Sink :: struct {
		lock:     sync.Mutex,
		got_snap: bool,
		snap_hdr: [8]u8,
		cols:     int,
		out:      [dynamic]u8,
	}
	sink := new(Sink, runtime.heap_allocator())
	defer { delete(sink.out); free(sink, runtime.heap_allocator()) }

	st, swhy := stream_open(sock, ticket, {
		user = sink,
		snapshot = proc(u: rawptr, data: []u8, cols, rows, cw, ch: int) {
			sk := (^Sink)(u)
			sync.lock(&sk.lock)
			sk.got_snap = true
			sk.cols = cols
			if len(data) >= 8 { copy(sk.snap_hdr[:], data[:8]) }
			sync.unlock(&sk.lock)
		},
		output = proc(u: rawptr, data: []u8) {
			sk := (^Sink)(u)
			sync.lock(&sk.lock)
			append(&sk.out, ..data)
			sync.unlock(&sk.lock)
		},
	})
	if !testing.expectf(t, swhy == "", "stream_open failed: %s", swhy) { return }
	defer stream_close(st)

	began := time.tick_now()
	for time.tick_since(began) < 5 * time.Second {
		sync.lock(&sink.lock)
		ok := sink.got_snap
		sync.unlock(&sink.lock)
		if ok { break }
		time.sleep(5 * time.Millisecond)
	}
	testing.expect(t, sink.got_snap, "received initial GHOSTSNP snapshot")
	testing.expect_value(t, string(sink.snap_hdr[:]), "GHOSTSNP")
	testing.expect(t, sink.cols > 0, "received initial resize cols")

	// Write echo command through Rex control API
	_, wec, wem := control_call_wait(c, "com.superlogical.terminal.write", fmt.tprintf(`{{"session_id":%s,"block_id":%s,"args":{{"data":"echo REX_OK_42\n"}}}}`, json_quote(sid), json_quote(bid)), allocator = context.temp_allocator)
	testing.expectf(t, wec == "", "terminal.write failed: %s (%s)", wec, wem)

	got_echo := false
	began = time.tick_now()
	for time.tick_since(began) < 5 * time.Second {
		sync.lock(&sink.lock)
		got_echo = strings.contains(string(sink.out[:]), "REX_OK_42")
		sync.unlock(&sink.lock)
		if got_echo { break }
		time.sleep(10 * time.Millisecond)
	}
	testing.expect(t, got_echo, "received echoed output over rex.data.terminal.v1")
}
