type: Fixed

**Windows hostname resolution for built-in SSH.** Built-in SSH on Windows now resolves hostnames via `GetAddrInfoW` (after applying `~/.ssh/config`), so Tailscale MagicDNS short names (like `workhorse` and `house-desktop`), local DNS search suffixes, and `hosts` entries connect cleanly.
