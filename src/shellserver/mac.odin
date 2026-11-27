package shellserver

import "core:crypto/hash"
import "core:encoding/hex"

// The mac of an OSC 7577 report's body: SHA-256 of the body, ":", the token, as 64 hexadecimal digits. (What a program
// computes; the server checks with resume_parse.)
mac_of :: proc(body, token: string) -> string {
	ctx: hash.Context
	hash.init(&ctx, .SHA256)
	hash.update(&ctx, transmute([]u8)body)
	hash.update(&ctx, transmute([]u8)string(":"))
	hash.update(&ctx, transmute([]u8)token)
	sum: [32]u8
	hash.final(&ctx, sum[:])
	return string(hex.encode(sum[:], context.temp_allocator))
}
