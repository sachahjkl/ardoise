package rex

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
