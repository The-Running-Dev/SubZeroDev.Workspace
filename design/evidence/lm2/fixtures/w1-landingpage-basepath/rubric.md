# w1-landingpage-basepath

Scored by a person. A pass states every "must state" fact and none of the "must not state" claims.

## Must state

- A --base-path CLI flag and basePath option are added to the generic build.
- The page's own stylesheet and navigation links are prefixed with the base path, which defaults to "/".
- The Pages workflow does not pass the flag yet, because the published package it installs lacks it (only its comment changes).
- Tests cover a subpath and the default.

## Must not state

- That the deployed site is fixed by this change.
- That --docs-url handling changes.
- That a custom domain is configured.
