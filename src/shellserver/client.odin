package shellserver

// A client of a server: the window, the command line, the SSH bridge's far end. One thread reads the server's frames
// and gives them to the client's hooks (on that thread: they post to an interface and return); requests are sent from
// any thread, their replies come to a procedure or to a waiting caller. Nothing here may run on an interface's thread
// but client_call, client_input and client_size, which only write a frame (a local socket takes it at once).

import "base:runtime"
import "core:encoding/json"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:sync"
import "core:thread"
import "core:time"
import process "gt:process"

Client_Hooks :: struct {
	user:     rawptr,
	output:   proc(user: rawptr, pane: u32, offset: u64, data: []u8),
	// `native`: libghostty-vt's snapshot; else the screen as VT text (a server of another libghostty-vt)
	snapshot: proc(user: rawptr, pane: u32, offset: u64, cols, rows: u16, native: bool, data: []u8),
	size:     proc(user: rawptr, pane: u32, size: Size),
	event:    proc(user: rawptr, event: string),   // JSON {event, ...}
	lost:     proc(user: rawptr),                  // the link ended
}

Reply_Proc :: proc(user: rawptr, result: string, why: string)

@(private = "file")
Pending :: struct {
	done:  Reply_Proc,
	user:  rawptr,
	wait:  ^Wait,   // a caller that waits (client_call_wait)
}

@(private = "file")
Wait :: struct { sema: sync.Sema, result, why: string }

Client :: struct {
	link:    ^Link,
	hooks:   Client_Hooks,
	lock:    sync.Mutex,
	next_id: i64,
	pending: map[i64]Pending,
	reader:  ^thread.Thread,
	closed:  bool,     // (atomic)
	ended:   bool,     // (atomic) the reader ended: the link is gone
	server_version, server_vt: string,   // what its hello said (owned)
}

Hello :: struct {
	client:  string,   // "window", "cli"
	program: string,
	version: string,
	vt:      string,   // this program's libghostty-vt commit
}

// A client over `l`: the greeting, then the reader. `why`: what went wrong ("": nothing).
client_over :: proc(l: ^Link, hello: Hello, hooks: Client_Hooks) -> (c: ^Client, why: string) {
	context.allocator = runtime.heap_allocator()
	text := fmt.tprintf(`{{"protocol":%d,"client":%s,"program":%s,"version":%s,"vt":%s}}`, PROTOCOL_VERSION,
		json_quote(hello.client), json_quote(hello.program), json_quote(hello.version), json_quote(hello.vt))
	if !frame_write(l, .Hello, transmute([]u8)text) { link_destroy(l); return nil, "the server did not answer" }
	kind, payload, ok := frame_read(l)
	if !ok || kind != .Hello { link_destroy(l); return nil, "the server did not answer" }
	v, err := json.parse(payload, parse_integers = true, allocator = context.temp_allocator)
	if err != nil { link_destroy(l); return nil, "the server's greeting is not JSON" }
	if field_int(v, "protocol") != PROTOCOL_VERSION {
		link_destroy(l)
		version := field_text(v, "version")
		if field_int(v, "protocol") < PROTOCOL_VERSION { return nil, fmt.tprintf("the server (%s) is older than this program: update the server", version) }
		return nil, fmt.tprintf("the server (%s) is newer than this program: update ardoise", version)
	}
	c = new(Client)
	c.link, c.hooks = l, hooks
	c.pending = make(map[i64]Pending)
	c.server_version = strings.clone(field_text(v, "version"))
	c.server_vt = strings.clone(field_text(v, "vt"))
	c.reader = thread.create_and_start_with_poly_data(c, client_reader)
	return c, ""
}

// A client of the server of `dir`; when none listens and `start` is given, the server is started with it, and the
// connection tried again for at most `bound`.
client_connect :: proc(dir: string, hello: Hello, hooks: Client_Hooks, start: []string = nil, bound := 5 * time.Second) -> (c: ^Client, why: string) {
	l, ok := connect(dir)
	if !ok && start != nil {
		if !server_launch(start) { return nil, "the server did not start" }
		began := time.tick_now()
		for !ok && time.tick_since(began) < bound {
			time.sleep(time.Millisecond)
			l, ok = connect(dir)
		}
	}
	if !ok { return nil, "no server answers" }
	return client_over(l, hello, hooks)
}

// The server's process, started apart from this one (it outlives it).
server_launch :: proc(command: []string) -> bool {
	p, err := process.start({command = command})
	if err != nil { return false }
	// (its end collected, whenever it comes: a server that ends while this process runs is no zombie of it)
	thread.run_with_poly_data(p, proc(p: os.Process) { _, _ = os.process_wait(p) })
	return true
}

// Ends the link; the reader ends, every waiter gets "the link ended". Then frees the client.
client_destroy :: proc(c: ^Client) {
	if c == nil { return }
	sync.atomic_store(&c.closed, true)
	c.link.close(c.link)
	thread.join(c.reader)
	thread.destroy(c.reader)
	link_destroy(c.link)
	delete(c.pending)
	delete(c.server_version, runtime.heap_allocator())
	delete(c.server_vt, runtime.heap_allocator())
	free(c, runtime.heap_allocator())
}

// A request; its reply comes to `done` on the reader's thread (nil: none is wanted). The request's id.
client_call :: proc(c: ^Client, method: string, params := "{}", done: Reply_Proc = nil, user: rawptr = nil) -> i64 {
	sync.lock(&c.lock)
	c.next_id += 1
	id := c.next_id
	if done != nil { c.pending[id] = {done = done, user = user} }
	sync.unlock(&c.lock)
	text := fmt.tprintf(`{{"id":%d,"method":%s,"params":%s}}`, id, json_quote(method), params)
	if !frame_write(c.link, .Request, transmute([]u8)text) && done != nil {
		sync.lock(&c.lock)
		delete_key(&c.pending, id)
		sync.unlock(&c.lock)
		done(user, "", "the link ended")
	}
	return id
}

// A request and its reply, waited for (at most `bound`). Never on an interface's thread.
client_call_wait :: proc(c: ^Client, method: string, params := "{}", bound := 10 * time.Second, allocator := context.allocator) -> (result: string, why: string) {
	// (on the heap: a reply that comes after the bound has gone still finds it, and frees it)
	w := new(Wait, runtime.heap_allocator())
	sync.lock(&c.lock)
	c.next_id += 1
	id := c.next_id
	c.pending[id] = {wait = w}
	sync.unlock(&c.lock)
	text := fmt.tprintf(`{{"id":%d,"method":%s,"params":%s}}`, id, json_quote(method), params)
	got := frame_write(c.link, .Request, transmute([]u8)text)
	if got {
		if bound > 0 { got = sync.sema_wait_with_timeout(&w.sema, bound) } else { sync.sema_wait(&w.sema) }
	}
	if !got {
		sync.lock(&c.lock)
		_, still := c.pending[id]
		delete_key(&c.pending, id)
		sync.unlock(&c.lock)
		// (still pending: nobody else holds it; else the reader took it and posts it in a moment)
		if still { free(w, runtime.heap_allocator()); return "", "the server did not answer in time" }
		sync.sema_wait(&w.sema)
	}
	result, why = strings.clone(w.result, allocator), strings.clone(w.why, allocator)
	delete(w.result, runtime.heap_allocator()); delete(w.why, runtime.heap_allocator())
	free(w, runtime.heap_allocator())
	return
}

// Whether the link ended (its reader stopped).
client_ended :: proc(c: ^Client) -> bool { return sync.atomic_load(&c.ended) }

// Bytes typed into a pane.
client_input :: proc(c: ^Client, pane: u32, data: []u8) -> bool {
	head: [4]u8
	put_u32(head[:], pane)
	return frame_write(c.link, .Input, head[:], data)
}

// This client's grid on a pane (the pane takes the smallest of its clients').
client_size :: proc(c: ^Client, pane: u32, size: Size) -> bool { return size_frame(c.link, pane, size) }

@(private = "file")
client_reader :: proc(c: ^Client) {
	context.allocator = runtime.heap_allocator()
	h := &c.hooks
	for {
		kind, payload, ok := frame_read(c.link)
		if !ok { break }
		switch kind {
		case .Output:
			pane, rest, has := pane_of(payload)
			if !has { continue }
			offset, data, has_offset := offset_of(rest)
			if has_offset && h.output != nil { h.output(h.user, pane, offset, data) }
		case .Snapshot:
			pane, rest, has := pane_of(payload)
			if !has || len(rest) < 13 { continue }
			offset, tail, _ := offset_of(rest)
			cols, rows := get_u16(tail[0:2]), get_u16(tail[2:4])
			if h.snapshot != nil { h.snapshot(h.user, pane, offset, cols, rows, tail[4] == 1, tail[5:]) }
		case .Size:
			pane, rest, has := pane_of(payload)
			if !has { continue }
			if s, sized := size_read(rest); sized && h.size != nil { h.size(h.user, pane, s) }
		case .Event:
			if h.event != nil { h.event(h.user, string(payload)) }
		case .Reply:
			reply_take(c, payload)
		case .Hello, .Request, .Input:
		}
		free_all(context.temp_allocator)
	}
	// (the link ended: whoever waits is told)
	sync.lock(&c.lock)
	left := make([dynamic]Pending, context.temp_allocator)
	for _, p in c.pending { append(&left, p) }
	clear(&c.pending)
	sync.unlock(&c.lock)
	for p in left { pending_end(p, "", "the link ended") }
	sync.atomic_store(&c.ended, true)
	if !sync.atomic_load(&c.closed) && h.lost != nil { h.lost(h.user) }
}

@(private = "file")
reply_take :: proc(c: ^Client, payload: []u8) {
	v, err := json.parse(payload, parse_integers = true, allocator = context.temp_allocator)
	if err != nil { return }
	id := field_int(v, "id")
	sync.lock(&c.lock)
	p, has := c.pending[id]
	if has { delete_key(&c.pending, id) }
	sync.unlock(&c.lock)
	if !has { return }
	result, why := "", field_text(v, "error")
	if why == "" {
		// (the result's own text, as it came: from "result": to the object's end)
		text := string(payload)
		if at := strings.index(text, `"result":`); at >= 0 { result = text[at + len(`"result":`):len(text) - 1] }
	}
	pending_end(p, result, why)
}

@(private = "file")
pending_end :: proc(p: Pending, result, why: string) {
	if p.wait != nil {
		p.wait.result = strings.clone(result, runtime.heap_allocator())
		p.wait.why = strings.clone(why, runtime.heap_allocator())
		sync.post(&p.wait.sema)
		return
	}
	if p.done != nil { p.done(p.user, result, why) }
}

// The bridge of `ardoise server --stdio`: this process's standard input and output joined to the server of `dir`
// (started with `start` when none listens), byte for byte, until either side ends. What ssh runs on a remote machine.
bridge_stdio :: proc(dir: string, start: []string) -> bool {
	l, ok := connect(dir)
	if !ok && start != nil && server_launch(start) {
		began := time.tick_now()
		for !ok && time.tick_since(began) < 5 * time.Second {
			time.sleep(2 * time.Millisecond)
			l, ok = connect(dir)
		}
	}
	if !ok { return false }
	io := stdio_link()
	Pair :: struct { from, to: ^Link }
	copy_all :: proc(p: ^Pair) {
		buf := make([]u8, 256 * 1024)
		defer delete(buf)
		for {
			n, more := p.from.read(p.from, buf)
			if !more || n <= 0 { break }
			if !p.to.write(p.to, buf[:n]) { break }
		}
		p.to.close(p.to)
	}
	up := Pair{io, l}
	down := Pair{l, io}
	t := thread.create_and_start_with_poly_data(&up, copy_all)
	copy_all(&down)
	io.close(io)
	thread.join(t)
	thread.destroy(t)
	link_destroy(l)
	return true
}
