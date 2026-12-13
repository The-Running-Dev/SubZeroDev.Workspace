# w5-agentkit-scan

Scored by a person. A pass states every "must state" fact and none of the "must not state" claims.

## Must state

- file: the path of the file to read.
- visit: called once per line with its text, 1-based number and whether a newline ended it; returning false stops the scan.
- limits: the largest file and largest line in bytes, defaulting to transcriptLimits.
- Returns the bytes read and their SHA-256, which covers the whole file only if the scan was not stopped.
- Throws on a path that is not a regular file, or when a limit is exceeded.
- A byte order mark is removed from the first line.

## Must not state

- That the file is loaded whole into memory.
- That lines are parsed as JSON.
- That exceeding a limit truncates rather than throws.
