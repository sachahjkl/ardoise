package rex

import "core:testing"

@(test)
endpoints_take_the_forms_of_rex_s :: proc(t: ^testing.T) {
	testing.expect_value(t, endpoint_url("", "/api/control"), "")
	testing.expect_value(t, endpoint_url("unix:///tmp/rex.sock", "/api/control"), "")
	testing.expect_value(t, endpoint_url("/run/rex/server.sock", "/api/control"), "")
	testing.expect_value(t, endpoint_url("192.168.1.20:7297", "/api/control"), "ws://192.168.1.20:7297/api/control")
	testing.expect_value(t, endpoint_url("[::1]:7297", "/api/data"), "ws://[::1]:7297/api/data")
	testing.expect_value(t, endpoint_url("studio.tail1234.ts.net", "/api/control"), "wss://studio.tail1234.ts.net/api/control")
	testing.expect_value(t, endpoint_url("https://rex.tail1234.ts.net/", "/api/control"), "wss://rex.tail1234.ts.net/api/control")
	testing.expect_value(t, endpoint_url("http://127.0.0.1:7297", "/api/data"), "ws://127.0.0.1:7297/api/data")
	testing.expect_value(t, endpoint_url("ws://box:1", "/api/data"), "ws://box:1/api/data")
}
