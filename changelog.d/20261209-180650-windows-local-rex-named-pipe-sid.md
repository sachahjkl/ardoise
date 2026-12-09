type: Fixed

**Local Rex server detection on Windows.** Ardoise now connects to the per-user Windows named pipe (`\\.\pipe\rex-<SID>`) used by `rex server`, and normalizes `npipe://` endpoints in `REX_SERVER` or explicit host addresses.
