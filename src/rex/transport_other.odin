#+build !linux
#+build !windows
package rex

resolve_local_socket :: proc(explicit := "", allocator := context.temp_allocator) -> (path: string, personal: bool) {
	return "", false
}

dial_endpoint :: proc(endpoint := "", autostart := true) -> (tr: ^Transport, why: string) {
	return nil, "Rex local transport not yet supported on this platform"
}
