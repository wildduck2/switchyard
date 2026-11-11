---
id: coverage-and-ci
title: "Coverage and CI"
summary: "Coverage measures which lines of your code a test run actually executed, and a continuous-integration job runs the whole suite on every push so a regression never reaches a reviewer. This lesson adds the `@vitest/coverage-v8` reporter (it is not bundled), reads the per-file table and the uncovered-line column, closes a gap by writing the missing test, turns coverage into a gate with a threshold that fails the run, and wires `vitest run` into a GitHub Actions workflow — while keeping clear that a covered line is an executed line, not a correct one."
minutes: 26
objectives:
  - "Add the `@vitest/coverage-v8` reporter and run `vitest run --coverage`"
  - "Read the coverage table: statements, branches, functions, lines, and uncovered line numbers"
  - "Close a coverage gap by writing the test the uncovered line names"
  - "Fail a run on a coverage threshold, and know why 100% is not the goal"
  - "Run the suite in CI with a GitHub Actions workflow and `vitest run`"
sources:
  - title: "Vitest: Coverage"
    url: https://vitest.dev/guide/coverage.html
  - title: "Vitest: Command Line Interface"
    url: https://vitest.dev/guide/cli.html
  - title: "GitHub Actions: Building and testing Node.js"
    url: https://docs.github.com/en/actions/automating-builds-and-tests/building-and-testing-nodejs
---

## What coverage measures

Coverage answers one narrow question: when the tests ran, which parts of the code ran with them? A line a test executed is **covered**; a line no test reached is **uncovered**. It is reported four ways — statements, branches, functions, and lines — and the useful one is usually **branches**, because an `if` with an untested arm is exactly the gap where bugs hide.

What coverage does *not* tell you is whether the code is correct. A line can be executed by a test that asserts nothing about it, and it still counts as covered. So read coverage as a map of your blind spots — the places no test looks at all — and never as a score to maximise. The last section comes back to this; keep it in mind from the start.

Vitest can collect coverage, but the engine that does it is a separate package. Vitest ships without a coverage provider, so the first `--coverage` run in a fresh project tells you to install one:

```text
$ npm install -D @vitest/coverage-v8
```

The version must match your Vitest version — `@vitest/coverage-v8` and `vitest` are released together, and mixing a `4.x` runner with a `5.x` provider prints `Running mixed versions is not supported` and produces a broken, zero-percent report. Install the one that matches, and pin both.

## Reading the report

Here is a function with four branches and a test file that exercises only two of them:

```text
// grade.ts
export function grade(score: number): string {
  if (score >= 90) return "A"
  if (score >= 80) return "B"
  if (score >= 70) return "C"
  return "F"
}
```

```text
// grade.test.ts
import { test, expect } from "vitest"
import { grade } from "./grade.ts"

test("90 and up is an A", () => {
  expect(grade(95)).toBe("A")
})

test("80s are a B", () => {
  expect(grade(85)).toBe("B")
})
```

Run the suite with coverage, limited to this one file:

```console
$ vitest run --coverage --coverage.include='grade.ts'

 RUN  v4.1.12 ~/lab/testing/coverage
      Coverage enabled with v8

 Test Files  1 passed (1)
      Tests  2 passed (2)

 % Coverage report from v8
----------|---------|----------|---------|---------|-------------------
File      | % Stmts | % Branch | % Funcs | % Lines | Uncovered Line #s
----------|---------|----------|---------|---------|-------------------
All files |   57.14 |       50 |     100 |      50 |
 grade.ts |   57.14 |       50 |     100 |      50 | 4-5
----------|---------|----------|---------|---------|-------------------
```

Both tests pass, but the table tells a second story. `% Branch` is `50` — half the `if` arms ran. `% Funcs` is `100`, because the one function was called. And the column that points you at the fix is the last one: **`Uncovered Line #s` is `4-5`** — lines 4 and 5 of `grade.ts`, the `"C"` and `"F"` cases, were never executed, because no test passed a score below 80. Coverage did not guess; it recorded exactly which lines your two tests missed.

```quiz
id: cac-uncovered
question: "A coverage report shows `grade.ts` at 100% functions but 50% branches, with `Uncovered Line #s` of `4-5`. What does that mean?"
options:
  - text: "The function was called, but the branches on lines 4-5 never ran — no test exercised those paths"
    correct: true
  - "Lines 4-5 have a syntax error the tests skipped over"
  - "The function is only half-written"
  - "Coverage could not parse lines 4-5"
explain: "100% functions means every function was entered at least once; 50% branches with lines 4-5 uncovered means specific conditional arms were never taken. The fix is a test whose input drives execution into those lines — here, a score below 80."
```

## Closing the gap

The uncovered column is a to-do list. Add the two tests it points at — a score in the 70s and one below:

```console
$ vitest run --coverage --coverage.include='grade.ts'

 RUN  v4.1.12 ~/lab/testing/coverage
      Coverage enabled with v8

 Test Files  1 passed (1)
      Tests  4 passed (4)

 % Coverage report from v8
----------|---------|----------|---------|---------|-------------------
File      | % Stmts | % Branch | % Funcs | % Lines | Uncovered Line #s
----------|---------|----------|---------|---------|-------------------
----------|---------|----------|---------|---------|-------------------

=============================== Coverage summary ===============================
Statements   : 100% ( 7/7 )
Branches     : 100% ( 6/6 )
Functions    : 100% ( 1/1 )
Lines        : 100% ( 4/4 )
================================================================================
```

Every branch now runs, and the per-file rows vanish — a fully covered run lists no files to fix, leaving only the summary. The counts in parentheses, like `Branches 100% ( 6/6 )`, are the raw numbers behind the percentage: six branch paths, all six taken.

## Making coverage a gate

A report you have to read by eye is easy to ignore. A **threshold** turns it into a pass/fail check: set a minimum, and the run fails when coverage drops below it. Revert to the two-test version and demand 90% line coverage:

```console
$ vitest run --coverage --coverage.include='grade.ts' --coverage.thresholds.lines=90

 Test Files  1 passed (1)
      Tests  2 passed (2)

 % Coverage report from v8
----------|---------|----------|---------|---------|-------------------
File      | % Stmts | % Branch | % Funcs | % Lines | Uncovered Line #s
----------|---------|----------|---------|---------|-------------------
All files |   57.14 |       50 |     100 |      50 |
 grade.ts |   57.14 |       50 |     100 |      50 | 4-5
----------|---------|----------|---------|---------|-------------------

ERROR: Coverage for lines (50%) does not meet global threshold (90%)
```

The tests all passed, but the command still **fails** — `ERROR: Coverage for lines (50%) does not meet global threshold (90%)`, and the process exits non-zero. That non-zero exit is the whole point: a CI job reads it and marks the build red. In a real project you set thresholds in `vitest.config.ts` under `test.coverage.thresholds` so every run enforces the same floor, rather than passing the flag by hand.

```quiz
id: cac-threshold
question: "Every test passes, but `vitest run --coverage` exits non-zero and prints a threshold error. Why?"
options:
  - text: "Coverage fell below a configured threshold; the threshold failure sets a non-zero exit even though the tests passed"
    correct: true
  - "A test secretly failed and Vitest hid it"
  - "The coverage provider crashed"
  - "`vitest run` always exits non-zero with `--coverage`"
explain: "Thresholds are a separate gate from the tests. When measured coverage is under the configured minimum, Vitest fails the run and exits non-zero, which is what makes a CI job enforce a coverage floor."
```

## Coverage is a floor, not a finish line

Push back on the number. 100% coverage means every line was *executed* during the suite — it says nothing about whether the assertions were meaningful. A test that calls `grade(95)` and asserts nothing still covers that line. You can reach 100% with tests that would pass no matter what the code returns. So treat a high number as necessary, not sufficient: it rules out "this code was never run," which is worth ruling out, but the quality of the assertions is still on you. Chasing the last few percent often means testing trivially-correct lines while a genuine bug sits behind an assertion that was too weak to catch it. Set a threshold you can hold, aim it at branches, and spend the saved effort on better assertions — the work of [[linting-and-formatting]] and careful test design does more for correctness than the last 3% of coverage.

## Running it in CI

Continuous integration runs your checks on a clean machine every time you push, so "it passed on my laptop" is never the last word. A GitHub Actions workflow is a YAML file in `.github/workflows/`; this one installs dependencies and runs the suite with coverage:

```text
# .github/workflows/ci.yml
name: CI
on:
  push:
    branches: [main]
  pull_request:
jobs:
  test:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: actions/setup-node@v4
        with:
          node-version: 22
          cache: npm
      - run: npm ci
      - run: npx vitest run --coverage
```

Two details make it work. `vitest run` — never bare `vitest` — is the one-shot form whose exit code the job reads; bare `vitest` would start watch mode and hang the runner forever. And `npm ci` installs exactly what the lockfile pins, including `@vitest/coverage-v8`, so the coverage step finds its provider. When the suite passes and coverage clears its threshold, the step exits `0` and the check goes green; a failed test or a missed threshold exits non-zero and the pull request is marked red before anyone reviews it. The same pattern carries the type tests, the linter, and the build you met in [[building-and-bundling]] — each is one more `run:` step, and the job is green only when all of them pass.

```mistakes
- **Expecting `--coverage` to work out of the box.** Vitest ships without a provider; `@vitest/coverage-v8` is a separate install, and it must match the Vitest version. A mismatched pair prints `Running mixed versions is not supported` and reports zero.
- **Reading 100% as "well tested."** Coverage counts executed lines, not meaningful assertions. A test that asserts nothing still covers its lines. High coverage rules out untested code; it does not prove correct code.
- **Chasing statements instead of branches.** Statement coverage hits 100% easily while an untested `else` hides a bug. Watch the branch column — that is where the missed paths are.
- **Running bare `vitest` in CI.** It starts watch mode and the job hangs until it times out. CI always uses `vitest run`.
- **Thinking a passing suite means a green build.** A coverage threshold is a separate gate. The tests can all pass and the run still fail — and should — when coverage is under the floor.
```

## Practice

```task
id: cac-close-the-gap
title: Cover every branch
goal: |
  Work in `~/lab/testing/cov`. A module `sign.ts` exports `sign(n: number): string` returning `"positive"` for `n > 0`, `"negative"` for `n < 0`, and `"zero"` otherwise — three branches. Write `sign.test.ts` with enough tests that every branch runs, and confirm the whole suite passes.

  Running `vitest run` must report three (or more) passing tests.
setup: |
  mkdir -p /home/learner/lab/testing/cov
  cd /home/learner/lab/testing/cov
  cat > sign.ts <<'EOF'
  export function sign(n: number): string {
    if (n > 0) return "positive"
    if (n < 0) return "negative"
    return "zero"
  }
  EOF
hints:
  - 'Three branches means at least three tests: a positive number, a negative number, and zero.'
  - 'Import `test` and `expect` from `"vitest"`; the test file must end in `.test.ts`.'
  - 'Check the suite with `vitest run`.'
checks:
  - name: The suite runs and at least three tests pass
    run: 'cd /home/learner/lab/testing/cov && NO_COLOR=1 vitest run 2>&1 | grep -qE "Tests +([3-9]|[0-9]{2,}) passed" && echo ok'
    expect: ok
  - name: zero is handled
    run: 'cd /home/learner/lab/testing/cov && printf ''import { sign } from "./sign.ts"\nconsole.log(sign(0))\n'' > _probe.ts && tsx _probe.ts'
    expect: zero
solution: |
  cd ~/lab/testing/cov
  cat > sign.test.ts <<'EOF'
  import { test, expect } from "vitest"
  import { sign } from "./sign.ts"

  test("positive", () => {
    expect(sign(5)).toBe("positive")
  })

  test("negative", () => {
    expect(sign(-5)).toBe("negative")
  })

  test("zero", () => {
    expect(sign(0)).toBe("zero")
  })
  EOF
  vitest run
```

```task
id: cac-ci-workflow
title: Write a CI workflow
goal: |
  Still in `~/lab/testing/cov`, write a GitHub Actions workflow at `.github/workflows/ci.yml` that checks out the code, sets up Node, installs with `npm ci`, and runs the test suite with `npx vitest run`. The run step must use `vitest run` (the one-shot form), not bare `vitest`.
setup: |
  mkdir -p /home/learner/lab/testing/cov
hints:
  - 'Workflows live under `.github/workflows/`; create that directory first.'
  - 'The run step is `- run: npx vitest run` — watch mode (bare `vitest`) would hang the job.'
  - 'A job needs `runs-on:` and a `steps:` list; use `actions/checkout` and `actions/setup-node`.'
checks:
  - name: The workflow runs the one-shot suite
    run: 'cd /home/learner/lab/testing/cov && grep -q "vitest run" .github/workflows/ci.yml && echo ok'
    expect: ok
solution: |
  cd ~/lab/testing/cov
  mkdir -p .github/workflows
  cat > .github/workflows/ci.yml <<'EOF'
  name: CI
  on:
    push:
      branches: [main]
    pull_request:
  jobs:
    test:
      runs-on: ubuntu-latest
      steps:
        - uses: actions/checkout@v4
        - uses: actions/setup-node@v4
          with:
            node-version: 22
            cache: npm
        - run: npm ci
        - run: npx vitest run --coverage
  EOF
  cat .github/workflows/ci.yml
```
