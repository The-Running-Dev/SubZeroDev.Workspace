# w1-memorykit-retrieve

Scored by a person. A pass states every "must state" fact and none of the "must not state" claims.

## Must state

- Query words are now deduplicated by stem (a new Stemmer using the FTS5 porter tokenizer), not only by case.
- The score cut is now checked before the page limit, so a full page whose next row is below the cut returns no cursor instead of leading to an empty page.
- Tests are added for both behaviours.

## Must not state

- That the database schema or a migration changes.
- That the stemmer writes words to the store (its table is in memory and the insert is rolled back).
- That the public retrieve request or result shape changes.
