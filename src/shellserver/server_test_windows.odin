#+build windows
package shellserver

import "base:runtime"
import "core:testing"
import "core:thread"
import "core:time"
import "gt:testkit"

// Windows named-pipe transport: listen (current-user SID SDDL), connect, accept, and concurrent overlapped read+write.
@(test)
windows_pipe_connects_and_echoes :: proc(t: ^testing.T) {
	dir := testkit.temp_folder(t, "ardoise-pipe")
	ls, why := listen(dir)
	if !testing.expectf(t, why == "", "listen failed: %s", why) { return }
	defer listen_close(&ls)

	Srv :: struct { ls: ^Listener, done: bool }
	srv := new(Srv, runtime.heap_allocator())
	srv.ls = &ls
	th := thread.create_and_start_with_poly_data(srv, proc(srv: ^Srv) {
		l, ok := accept(srv.ls)
		if !ok { return }
		defer link_destroy(l)
		buf: [64]u8
		if n, rok := l.read(l, buf[:]); rok && n > 0 {
			_ = l.write(l, buf[:n])
		}
		srv.done = true
	})

	c, ok := connect(dir)
	if !testing.expect(t, ok, "connect to own pipe") {
		listen_close(&ls)
		thread.join(th); thread.destroy(th); free(srv, runtime.heap_allocator())
		return
	}
	defer link_destroy(c)
	testing.expect(t, c.write(c, transmute([]u8)string("ping")), "client write")
	got: [64]u8
	n, rok := c.read(c, got[:])
	testing.expect(t, rok && string(got[:n]) == "ping", "client read echo")

	began := time.tick_now()
	for !srv.done && time.tick_since(began) < 5 * time.Second { time.sleep(2 * time.Millisecond) }
	thread.join(th); thread.destroy(th); free(srv, runtime.heap_allocator())
}
