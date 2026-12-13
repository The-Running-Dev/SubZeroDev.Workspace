# LM2 fixtures and acceptance checks (S8)

The inputs and checks for the model comparison in
[`local-model-evaluation.md`](../../local-model-evaluation.md), *LM2 — model
comparison*. Thresholds, the timeout and the request settings are that
method's and are not repeated here. No model was run to make or test them.

```powershell
node --test design/evidence/lm2/checks.test.mjs
```

## Layout

- `fixtures/<id>/`: `fixture.json` (public repository, pinned commit, path,
  licence and the check's data), `task.txt` and `excerpt.txt` (sent as they
  are). The `id` starts with the workload.
- W1 and W5 have `rubric.md` and are **scored by a person**.
- W2, W3, W4, W6 and W7 have `known-good.txt` and `known-bad.txt`, and are
  scored by `node design/evidence/lm2/checks.mjs <id> <answer-file>`.
- `budget/empty.json` is the empty-excerpt request for *T*.
  `budget/multibyte.json` fills `task` + `excerpt` to the byte limit.
- `licences/`: the MIT notices of the repositories the excerpts are copied
  from.

Some excerpts carry a seeded defect or compiler error (W2, W4). The pinned
commit holds the code without it.

## What a pass is

| Workload | Pass |
|---|---|
| W2 | A `LINE n: ...` finding names a seeded line and describes the defect. Other findings are counted as `falseFindings` and do not fail the fixture. |
| W3 | The drafted test file passes on `module.txt` and fails on `mutant.txt`. |
| W4 | `LINE:` is the line holding the seeded error and `CAUSE:` matches. The diagnostics were produced by TypeScript 5.9.3. |
| W6 | The whole response is JSON that validates against `schema.json` and equals `expected.json`. `valid` is reported apart from `matches`. |
| W7 | Lines outside the named range are unchanged, the instructed change is present, and `tests.txt` passes. |

W2 and W4 match the description with regular expressions, so a correct answer
in unexpected words is rejected. Read the rejected ones before reporting.

The W7 tests are written for these fixtures with `node:test`, because the
source projects use a test runner this repository does not require.

## Model-written code

W3 and W7 run code the model wrote. It runs in a temporary directory under
Node's permission model: it can read that directory, and cannot write files or
start processes or workers. Node 22 has no network permission, so treat the
network as open.
