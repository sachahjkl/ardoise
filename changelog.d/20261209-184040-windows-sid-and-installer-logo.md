type: Fixed

**Windows local Rex named pipe lookup and installer logo.** Fixed the UTF-16 error check in `current_user_sid` (which caused Windows to skip `\\.\pipe\rex-<SID>`), added `ERROR_PIPE_BUSY` retry, and wired Ardoise's 256 px PNG logo into the installer dialog.
