# w5-plugins-confine

Scored by a person. A pass states every "must state" fact and none of the "must not state" claims.

## Must state

- root: the directory the result must stay inside.
- relativePath: the path to join to it; backslashes are treated as separators.
- Returns the resolved path inside root.
- Throws for an absolute path (POSIX, drive or UNC form), a ".." segment, or a result outside root.
- The check is lexical: it does not follow symbolic links or touch the file system.

## Must not state

- That it checks that the file exists.
- That it resolves symbolic links.
- That it creates directories.
