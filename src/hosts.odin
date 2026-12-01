package ardoise

// Every host in one window (src/md/features/hosts.md): this computer first, then each Rex server of the host list that
// the local server keeps (hosts.list, hosts_changed). Each host has a connection of its own. The local connection's
// reader applies the list: it starts the connection of a host that comes, and hands a host that goes to the interface,
// which lets the window leave it and stops its connection on a task.

import "base:runtime"
import "core:encoding/json"
import "core:fmt"
import "core:slice"
import "core:strings"
import "core:sync"
import i18n "gt:i18n"
import tasks "gt:tasks"
import "gt:ui"

Host :: struct {
	id:           string,     // Rex's host id ("" for this computer; owned)
	label:        string,     // owned
	endpoints:    []string,   // owned
	conn:         ^Conn,
	// the interface's side
	model:        ^Model,     // this host's latest model (model_take)
	model_serial: u64,
}

Hosts :: struct {
	lock:     sync.Mutex,
	local:    ^Host,            // this computer: never replaced (the interface reads it without the lock)
	list:     [dynamic]^Host,   // [0]: this computer
	gone:     [dynamic]^Host,   // dropped by the list, for the interface to let go
	hash:     string,           // of the list last applied (owned)
	local_id: string,           // this computer's host_id (owned)
	serial:   u64,              // a change of the list
}

hosts_make :: proc(local: ^Conn) -> ^Hosts {
	heap := runtime.heap_allocator()
	hs := new(Hosts, heap)
	hs.list = make([dynamic]^Host, heap)
	hs.gone = make([dynamic]^Host, heap)
	h := new(Host, heap)
	h.label = strings.clone(i18n.tr("This computer"), heap)
	h.conn = local
	hs.local = h
	append(&hs.list, h)
	if local != nil {
		local.hosts = hs
		delete(local.label, heap)
		local.label = strings.clone(h.label, heap)
	}
	return hs
}

// The interface's copy of the list: the hosts shown this frame.
hosts_shown :: proc(hs: ^Hosts, allocator := context.temp_allocator) -> []^Host {
	sync.lock(&hs.lock)
	defer sync.unlock(&hs.lock)
	return slice.clone(hs.list[:], allocator)
}

hosts_hash_differs :: proc(hs: ^Hosts, hash: string) -> bool {
	sync.lock(&hs.lock)
	defer sync.unlock(&hs.lock)
	return hash == "" || hash != hs.hash
}

// Asks the local server who it is (a host of the list that is this computer is not shown twice), then its hosts.
hosts_refresh :: proc(c: ^Conn) {
	conn_call(c, "server.status", "{}", proc(user: rawptr, res, ec, _em: string) {
		c := (^Conn)(user)
		if ec == "" {
			if v, err := json.parse_string(res, parse_integers = true, allocator = context.temp_allocator); err == nil {
				sync.lock(&c.hosts.lock)
				delete(c.hosts.local_id, runtime.heap_allocator())
				c.hosts.local_id = strings.clone(json_text(v, "host_id"), runtime.heap_allocator())
				sync.unlock(&c.hosts.lock)
			}
		}
		conn_call(c, "hosts.list", "{}", proc(user: rawptr, res, ec, _em: string) {
			if ec != "" { return }
			c := (^Conn)(user)
			if v, err := json.parse_string(res, parse_integers = true, allocator = context.temp_allocator); err == nil { hosts_apply(c, v) }
		}, c)
	}, c)
}

// The list as the server gave it: a host that comes gets its connection; a host that goes, or whose endpoints changed,
// goes to \`gone\`. The local connection's reader runs it.
@(private = "file")
hosts_apply :: proc(local: ^Conn, v: json.Value) {
	heap := runtime.heap_allocator()
	hs := local.hosts
	listed, _ := json_field(v, "hosts").(json.Array)
	sync.lock(&hs.lock)
	defer sync.unlock(&hs.lock)
	delete(hs.hash, heap)
	hs.hash = strings.clone(json_text(v, "hash"), heap)
	kept := make([dynamic]^Host, heap)
	append(&kept, hs.local)
	for hv in listed {
		id := json_text(hv, "id")
		if id == "" || (hs.local_id != "" && json_text(hv, "host_id") == hs.local_id) { continue }
		eps := make([dynamic]string, context.temp_allocator)
		if arr, ok := json_field(hv, "endpoints").(json.Array); ok {
			for e in arr { if s, is := e.(json.String); is && s != "" { append(&eps, s) } }
		}
		if len(eps) == 0 { continue }
		label := json_text(hv, "label")
		old: ^Host
		for h in hs.list[1:] { if h.id == id { old = h } }
		if old != nil && old.label == label && slice.equal(old.endpoints, eps[:]) {
			append(&kept, old)
			continue
		}
		h := new(Host, heap)
		h.id = strings.clone(id, heap)
		h.label = strings.clone(label, heap)
		h.endpoints = make([]string, len(eps), heap)
		for e, i in eps { h.endpoints[i] = strings.clone(e, heap) }
		h.conn = conn_start(h.endpoints, label, local = false)
		sync.lock(&h.conn.lock)
		h.conn.wake, h.conn.wake_user = local.wake, local.wake_user
		sync.unlock(&h.conn.lock)
		append(&kept, h)
	}
	for h in hs.list[1:] {
		if !slice.contains(kept[:], h) { append(&hs.gone, h) }
	}
	delete(hs.list)
	hs.list = kept
	hs.serial += 1
	conn_wake(local)
}

// The interface lets go of the hosts the list dropped: the window leaves one it shows, and its connection stops on a
// task (a stop joins threads).
hosts_follow :: proc(app: ^App) {
	hs := app.hosts
	sync.lock(&hs.lock)
	gone := slice.clone(hs.gone[:], context.temp_allocator)
	clear(&hs.gone)
	sync.unlock(&hs.lock)
	for h in gone {
		if app.host == h { host_show(app, hs.local, 0) }
		tasks.add(&app.pool, proc(data: rawptr) { host_free((^Host)(data)) }, h)
	}
}

host_free :: proc(h: ^Host) {
	heap := runtime.heap_allocator()
	conn_stop(h.conn)
	model_free(h.model)
	delete(h.id, heap)
	delete(h.label, heap)
	for e in h.endpoints { delete(e, heap) }
	delete(h.endpoints, heap)
	free(h, heap)
}

hosts_free :: proc(hs: ^Hosts) {
	heap := runtime.heap_allocator()
	for h in hs.list { host_free(h) }
	for h in hs.gone { host_free(h) }
	delete(hs.list)
	delete(hs.gone)
	delete(hs.hash, heap)
	delete(hs.local_id, heap)
	free(hs, heap)
}

// The window shows \`h\`'s session \`session\` (0: the one it shows, else its first).
host_show :: proc(app: ^App, h: ^Host, session: u32) {
	if h == nil { return }
	if app.host != h {
		app.host = h
		app.conn = h.conn
		app.model = h.model
		app.model_serial = 0
		app.focus = 0
		app.session = 0
	}
	if session != 0 { session_show(app, session) }
	host_settle(app)
}

// The host that holds the session \`id\`.
host_of_session :: proc(app: ^App, id: u32) -> ^Host {
	for h in hosts_shown(app.hosts) {
		if model_session(h.model, id) != nil { return h }
	}
	return nil
}

// A new session on \`h\`, shown when it comes.
host_new_session :: proc(app: ^App, h: ^Host) {
	host_show(app, h, 0)
	session_new(app, "")
}

// "label endpoint [endpoint...]", as \`rex hosts add\` takes them: the host goes to the local server's list.
host_add :: proc(app: ^App, line: string) -> bool {
	fields := strings.fields(line, context.temp_allocator)
	if len(fields) < 2 { return false }
	eps := make([dynamic]string, context.temp_allocator)
	for e in fields[1:] { append(&eps, json_quoted(e)) }
	local := app.hosts.local.conn
	conn_call(local, "hosts.put", fmt.tprintf(`{{"host":{{"label":%s,"endpoints":[%s],"added_from":"Ardoise"}}}}`,
		json_quoted(fields[0]), strings.join(eps[:], ",", context.temp_allocator)), proc(user: rawptr, _res, ec, em: string) {
		if ec != "" { refused_post((^App)(user), em != "" ? em : ec) }
	}, app)
	return true
}

host_remove :: proc(app: ^App, h: ^Host) {
	if h == nil || h.id == "" { return }
	conn_call(app.hosts.local.conn, "hosts.remove", fmt.tprintf(`{{"id":%s}}`, json_quoted(h.id)), proc(user: rawptr, _res, ec, em: string) {
		if ec != "" { refused_post((^App)(user), em != "" ? em : ec) }
	}, app)
}

_ :: ui
