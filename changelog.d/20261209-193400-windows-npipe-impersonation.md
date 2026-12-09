type: Fixed

**Windows named pipe `peer_credentials` authentication.** Ardoise now opens Windows Rex named pipes with `SECURITY_SQOS_PRESENT | SECURITY_IMPERSONATION` and sends an initial 0-byte write so `rex server`'s `ImpersonateNamedPipeClient` identifies the local user instead of returning `403 Forbidden`.
