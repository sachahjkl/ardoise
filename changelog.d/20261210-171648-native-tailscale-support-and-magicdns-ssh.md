type: Added

**Native Tailscale support and MagicDNS SSH**: Automatically resolve bare Tailscale hostnames to their MagicDNS FQDN (`*.ts.net`) and connect directly to Rex Tailscale Serve (`wss://<host>.ts.net:7297`, then port 443) without SSH. Also apply `~/.ssh/config` and OS MagicDNS resolution on Linux as well as Windows for built-in SSH.
