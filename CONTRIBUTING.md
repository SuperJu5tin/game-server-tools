# Repository contribution notes

## Destructive file operations

Avoid `rm -f` in repository scripts and documentation. Prefer a safer, targeted alternative. If deleting files forcefully is genuinely unavoidable, ask for confirmation before making that change.

Use temporary directories for test fixtures and clean them up only within the fixture's own temporary directory. Do not add broad deletion commands that could affect user data or server files.
