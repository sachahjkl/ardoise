package rex

import "core:encoding/json"
import "core:testing"

// Cross-platform unit tests for Rex protocol framing helpers (ticket decoding, JSON quoting/extraction, APC scanning).
@(test)
rex_protocol_helpers :: proc(t: ^testing.T) {
	tok, ok := decode_ticket("AAAAAAAAAAAAAAAAAAAAAA")
	testing.expect(t, ok, "22-char base64url ticket decodes")
	for b in tok { testing.expect_value(t, b, u8(0)) }

	_, bad := decode_ticket("short")
	testing.expect(t, !bad, "short ticket rejected")

	testing.expect_value(t, json_quote("a\"b\\c\n"), `"a\"b\\c\n"`)

	raw := `{"type":"response","id":"1","seq":0,"payload":{"session_id":"s1","nested":{"payload":123}}}`
	testing.expect_value(t, json_extract_raw_field(raw, "payload"), `{"session_id":"s1","nested":{"payload":123}}`)

	needle := transmute([]u8)string("\x1b_rex1;42;")
	hay := transmute([]u8)string("hello\x1b_rex1;42;{}tail")
	testing.expect_value(t, bytes_index(hay, needle), 5)
	testing.expect_value(t, partial_prefix_tail(transmute([]u8)string("abc\x1b_rex"), needle), 5)
	testing.expect_value(t, partial_prefix_tail(transmute([]u8)string("abcdef"), needle), 0)
}

// Rex pushes events wrapped in payload.type / payload.payload, with session events nested under session_event.
@(test)
rex_event_envelope_unwraps_server_and_session_events :: proc(t: ^testing.T) {
	srv_raw := `{"type":"event","seq":1,"payload":{"type":"session_created","payload":{"session":{"session_id":"session:1","label":"work"}}}}`
	v1, err1 := json.parse_string(srv_raw, parse_integers = true, allocator = context.temp_allocator)
	testing.expect(t, err1 == nil)
	name1, sid1, pl1 := parse_event_envelope(v1)
	testing.expect_value(t, name1, "session_created")
	testing.expect_value(t, sid1, "")
	testing.expect_value(t, jstr(jfield(pl1, "session"), "session_id"), "session:1")

	ses_raw := `{"type":"event","seq":2,"payload":{"type":"session_event","payload":{"session_id":"session:42","event":{"type":"session_view_changed","payload":{"revision":7}}}}}`
	v2, err2 := json.parse_string(ses_raw, parse_integers = true, allocator = context.temp_allocator)
	testing.expect(t, err2 == nil)
	name2, sid2, pl2 := parse_event_envelope(v2)
	testing.expect_value(t, name2, "session_view_changed")
	testing.expect_value(t, sid2, "session:42")
	testing.expect_value(t, jint(pl2, "revision"), i64(7))
}
