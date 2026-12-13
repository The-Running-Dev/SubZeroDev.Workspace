# w1-pluginkit-order

Scored by a person. A pass states every "must state" fact and none of the "must not state" claims.

## Must state

- The topological ordering of resolved plugins no longer recurses; it uses an explicit stack.
- The reason is that a deep dependency chain could overflow the call stack.
- The ordering is unchanged: dependencies first, ties in input order.
- Both the Node and the .NET implementations change, each with a long-chain test.

## Must not state

- That cycle detection or the resolution rules change.
- That the change is a performance optimisation measured by a benchmark.
- That a public API changes.
