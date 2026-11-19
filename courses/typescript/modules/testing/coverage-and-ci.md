---
id: coverage-and-ci
title: "Coverage and CI"
summary: "Coverage measures which lines of your code a test run executed, and a continuous integration job runs the whole suite on every push, so that a regression never reaches a reviewer. This lesson adds the `@vitest/coverage-v8` provider, which Vitest does not bundle, and reads the table for each file with its column of uncovered lines. It closes a gap by writing the missing tests, turns coverage into a gate with a threshold that fails the run, and wires `vitest run` into a GitHub Actions workflow. Through all of it, a covered line is an executed line, not a correct one."
minutes: 26
objectives:
  - "Add the `@vitest/coverage-v8` provider and run `vitest run --coverage`"
  - "Read the coverage table, with statements, branches, functions, lines and the numbers of the uncovered lines"
  - "Close a coverage gap by writing the tests that the uncovered lines ask for"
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

Coverage answers one narrow question. When the tests ran, which parts of the code ran with them? A line that a test executed is *covered*, and a line that no test reached is *uncovered*. The report counts four things, which are statements, branches, functions and lines. Branches is usually the useful one, because an `if` with an untested side is exactly the gap where bugs hide.

What coverage does not tell you is whether the code is correct. A test can execute a line and assert nothing about it, and the line still counts as covered. So read coverage as a map of your blind spots, the places that no test looks at, and never as a score to push up. The last section comes back to this, so keep it in mind from the start.

Vitest can collect coverage, but the engine that does it is a separate package. Vitest ships without a coverage provider, so the first `--coverage` run in a project without one stops before any test runs. In CI, where no terminal is attached, it prints one line and exits with status 1.

```text
 MISSING DEPENDENCY  Cannot find dependency '@vitest/coverage-v8'
```

In a terminal, Vitest also asks `Do you want to install @vitest/coverage-v8?`. A yes installs the version that matches your Vitest and tells you to run the command again. To install it yourself, name the version that `vitest --version` prints first, such as `vitest/4.1.12`.

```text
$ npm install -D @vitest/coverage-v8@4.1.12
```

The version must match, because `@vitest/coverage-v8` and `vitest` are released together. When the two differ, every coverage run prints a warning that names both versions and says `Running mixed versions is not supported and may lead into bugs`. Install the one that matches, and pin both in `package.json`.

## Reading the report

Here is a function with four outcomes, `"A"`, `"B"`, `"C"` and `"F"`, and a test file that checks only two of them.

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

Run the suite with coverage, limited to this one file.

```console
$ vitest run --coverage --coverage.include='grade.ts'

 RUN  v4.1.12 /home/learner/lab/testing/coverage
      Coverage enabled with v8

 ✓ grade.test.ts (2 tests) 1ms
   ✓ 90 and up is an A 1ms
   ✓ 80s are a B 0ms

 Test Files  1 passed (1)
      Tests  2 passed (2)
   Start at  15:47:46
   Duration  82ms (transform 8ms, setup 0ms, import 14ms, tests 1ms, environment 0ms)

 % Coverage report from v8
----------|---------|----------|---------|---------|-------------------
File      | % Stmts | % Branch | % Funcs | % Lines | Uncovered Line #s
----------|---------|----------|---------|---------|-------------------
All files |   57.14 |       50 |     100 |      50 |
 grade.ts |   57.14 |       50 |     100 |      50 | 4-5
----------|---------|----------|---------|---------|-------------------
```

`Coverage enabled with v8` under the `RUN` line confirms that the provider loaded. The tests and the summary print as in any run. The table comes last, with one row for each file and an `All files` row that adds them up.

Both tests pass, but the table tells a second story. `% Stmts` is `57.14`, because 4 of the 7 statements ran. `% Branch` is `50`, because 3 of the 6 branch paths ran, and each `if` has two of them, the side where the condition holds and the side where it does not. `% Funcs` is `100`, because the one function was called. `% Lines` is `50`, because 2 of the 4 lines with code ran. In a terminal, the numbers are colored, green at 80 or more, yellow from 50 and red below 50.

The last column points you at the fix. `Uncovered Line #s` is `4-5`, so lines 4 and 5 of `grade.ts`, the `"C"` and `"F"` cases, never ran, because no test passed a score below 80. Coverage did not guess. It recorded exactly which lines your two tests missed.

The run also writes a `coverage` folder next to the tests. It holds an HTML version of the same report in `coverage/index.html`, plus `clover.xml` and `coverage-final.json` for other tools. Each coverage run deletes the folder and writes it again, so add `coverage` to `.gitignore`.

```quiz
id: cac-uncovered
question: "A coverage report shows `grade.ts` at 100% functions but 50% branches, with `Uncovered Line #s` of `4-5`. What does that mean?"
options:
  - text: "The function was called, but lines 4-5 never ran, because no test sent an input down those paths"
    correct: true
  - "Lines 4-5 have a syntax error, because coverage skips lines that do not compile"
  - "The function is half written, because the branch percentage measures how complete the code is"
  - "Coverage could not read lines 4-5, because it reports lines that it cannot parse as uncovered"
explain: "100% functions means that every function was entered at least once. 50% branches with lines 4-5 uncovered means that some sides of the conditions were never taken. The fix is a test whose input drives the run into those lines, here a score below 80."
```

## Closing the gap

The uncovered column is a to-do list. Add the two tests that it points at, one with a score in the 70s and one below 70, to `grade.test.ts`.

```text
test("70s are a C", () => {
  expect(grade(75)).toBe("C")
})

test("below 70 is an F", () => {
  expect(grade(50)).toBe("F")
})
```

Run the same command again.

```console
$ vitest run --coverage --coverage.include='grade.ts'

 RUN  v4.1.12 /home/learner/lab/testing/coverage
      Coverage enabled with v8

 ✓ grade.test.ts (4 tests) 1ms
   ✓ 90 and up is an A 1ms
   ✓ 80s are a B 0ms
   ✓ 70s are a C 0ms
   ✓ below 70 is an F 0ms

 Test Files  1 passed (1)
      Tests  4 passed (4)
   Start at  15:47:56
   Duration  80ms (transform 9ms, setup 0ms, import 15ms, tests 1ms, environment 0ms)

 % Coverage report from v8
----------|---------|----------|---------|---------|-------------------
File      | % Stmts | % Branch | % Funcs | % Lines | Uncovered Line #s
----------|---------|----------|---------|---------|-------------------
All files |     100 |      100 |     100 |     100 |
 grade.ts |     100 |      100 |     100 |     100 |
----------|---------|----------|---------|---------|-------------------
```

Every branch now runs. Both rows read `100` in every column, and `Uncovered Line #s` is empty, so nothing is left to point at.

The table shows percentages only. To see the counts behind them, ask for the `text-summary` reporter instead of the default table.

```console
$ vitest run --coverage --coverage.include='grade.ts' --coverage.reporter=text-summary

 RUN  v4.1.12 /home/learner/lab/testing/coverage
      Coverage enabled with v8

 ✓ grade.test.ts (4 tests) 1ms
   ✓ 90 and up is an A 1ms
   ✓ 80s are a B 0ms
   ✓ 70s are a C 0ms
   ✓ below 70 is an F 0ms

 Test Files  1 passed (1)
      Tests  4 passed (4)
   Start at  15:50:12
   Duration  81ms (transform 9ms, setup 0ms, import 14ms, tests 1ms, environment 0ms)

 % Coverage report from v8

=============================== Coverage summary ===============================
Statements   : 100% ( 7/7 )
Branches     : 100% ( 6/6 )
Functions    : 100% ( 1/1 )
Lines        : 100% ( 4/4 )
================================================================================
```

`text-summary` drops the row for each file and prints one total for each measure, with the raw counts in parentheses. `Branches     : 100% ( 6/6 )` means six branch paths, two for each `if`, and all six taken. `Statements` counts 7, the three `if` statements and the four `return` statements. `Lines` counts 4, the lines 2 to 5 that hold code. With only the first two tests, the same reporter prints `Statements   : 57.14% ( 4/7 )`, `Branches     : 50% ( 3/6 )` and `Lines        : 50% ( 2/4 )`, which are the counts behind the first table. This reporter writes no files, and the folder from the last run is gone, because each coverage run clears it first.

## Making coverage a gate

A report that you have to read by eye is easy to ignore. A *threshold* turns it into a check that passes or fails. Set a minimum, and the run fails when coverage drops below it. Go back to the version with two tests, and demand 90% line coverage.

```console
$ vitest run --coverage --coverage.include='grade.ts' --coverage.thresholds.lines=90

 RUN  v4.1.12 /home/learner/lab/testing/coverage
      Coverage enabled with v8

 ✓ grade.test.ts (2 tests) 1ms
   ✓ 90 and up is an A 1ms
   ✓ 80s are a B 0ms

 Test Files  1 passed (1)
      Tests  2 passed (2)
   Start at  15:47:56
   Duration  80ms (transform 9ms, setup 0ms, import 14ms, tests 1ms, environment 0ms)

 % Coverage report from v8
----------|---------|----------|---------|---------|-------------------
File      | % Stmts | % Branch | % Funcs | % Lines | Uncovered Line #s
----------|---------|----------|---------|---------|-------------------
All files |   57.14 |       50 |     100 |      50 |
 grade.ts |   57.14 |       50 |     100 |      50 | 4-5
----------|---------|----------|---------|---------|-------------------
ERROR: Coverage for lines (50%) does not meet global threshold (90%)
$ echo $?
1
```

The tests all pass, and the table is the same as before, but the last line of the run is new. `ERROR: Coverage for lines (50%) does not meet global threshold (90%)` names the measure, the value that the run measured and the floor that you set. `global` means that the floor applies to the totals of all files, as opposed to a floor that you set for one pattern of files. `echo $?` prints `1`, the exit status of the run. That status is what matters, because a CI job reads it and marks the build as failed. In a real project, you set thresholds in `vitest.config.ts` under `test.coverage.thresholds`, so that every run enforces the same floor without a flag.

```quiz
id: cac-threshold
question: "Every test passes, but `vitest run --coverage` exits non-zero and prints a threshold error. Why?"
options:
  - text: "Coverage fell below a configured threshold, because a missed threshold fails the run even when every test passes"
    correct: true
  - "A test failed in secret, because Vitest hides failures when coverage is on"
  - "The coverage provider crashed, because a crash prints as a threshold error"
  - "`--coverage` always makes the run exit non-zero, because coverage counts as a warning"
explain: "Thresholds are a gate apart from the tests. When the measured coverage is under the configured minimum, Vitest fails the run and exits non-zero, which is how a CI job enforces a coverage floor."
```

## Coverage is a floor, not a finish line

Push back on the number. 100% coverage means that every line was executed during the suite. It says nothing about whether the assertions meant anything. A test that calls `grade(95)` and asserts nothing still covers that line, and you can reach 100% with tests that pass no matter what the code returns. So treat a high number as necessary but not enough. It rules out code that never ran, which is worth ruling out, but the quality of the assertions is still on you. Chasing the last few percent often means testing lines that are plainly correct, while a real bug sits behind an assertion too weak to catch it. Set a threshold that you can hold, aim it at branches, and spend the effort that you save on better assertions. Careful test design does more for correctness than the last 3% of coverage, and so do the lint rules that [[linting-and-formatting]] covers next.

## Running it in CI

Continuous integration runs your checks on a clean machine every time you push, so that a pass on your laptop is never the last word. A GitHub Actions workflow is a YAML file in `.github/workflows/`, and this one installs the dependencies and runs the suite with coverage.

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

Each part has a job. `on` starts the workflow on a push to `main` and on every pull request. `runs-on: ubuntu-latest` gives the job a fresh Linux machine. `actions/checkout` copies the repository onto it, and `actions/setup-node` installs Node 22 and keeps the npm download cache between runs. `npm ci` installs exactly what the lockfile pins, including `@vitest/coverage-v8`, so the coverage step finds its provider. If the provider is missing from `package.json`, the step prints the `MISSING DEPENDENCY` line from the start of this lesson and fails, because no terminal is there to answer the install question.

The last step runs `vitest run`, the form that runs once and exits with a status. GitHub Actions sets the `CI` variable, and with `CI` set, even bare `vitest` runs once instead of watching, but `vitest run` says what you mean and does not depend on the variable. When the suite passes and coverage clears its threshold, the step exits `0` and the check turns green. A failed test or a missed threshold exits non-zero, and the pull request shows a failed check before anyone reviews it. The same pattern carries the type tests from this module, the linter and the build from [[building-and-bundling]]. Each is one more `run:` step, and the job is green only when all of them pass.

## Mistakes

```mistakes
- **Expecting `--coverage` to work with no setup.** Vitest ships without a provider. `@vitest/coverage-v8` is a separate install, and its version must match the Vitest version. A run without it stops with `MISSING DEPENDENCY`, and a pair with different versions warns `Running mixed versions is not supported` on every run.
- **Reading 100% as well tested.** Coverage counts executed lines, not meaningful assertions. A test that asserts nothing still covers its lines. High coverage rules out untested code, but it does not prove the code correct.
- **Watching statements instead of branches.** Statement coverage reaches 100% easily while the false side of an `if` never runs. Watch the branch column, because that is where the missed paths are.
- **Leaving the provider out of `package.json`.** Installed with `--no-save` or globally, it works on your laptop, but `npm ci` in CI installs only what the lockfile lists. The coverage step then stops with `MISSING DEPENDENCY` and exits 1.
- **Thinking that a passing suite means a green build.** A coverage threshold is a separate gate. The tests can all pass and the run still fail, and it should, when coverage is under the floor.
- **Committing the `coverage` folder.** Every coverage run writes it again with HTML, XML and JSON files. Add it to `.gitignore`.
```

## Practice

```task
id: cac-close-the-gap
title: Cover every branch
goal: |
  Work in `~/lab/testing/cov`. The setup writes a module `sign.ts`, which exports `sign(n: number): string`. It returns `"positive"` when `n > 0`, `"negative"` when `n < 0` and `"zero"` otherwise, so it has three branches. Write `sign.test.ts` with enough tests that every branch runs.

  One check runs `vitest run`, looks for at least three passing tests, and prints `ok`. The last calls `sign(0)` and must print exactly:

  ```
  zero
  ```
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
  - 'Three branches need at least three tests, with a positive number, a negative number and zero.'
  - 'Import `test` and `expect` from `"vitest"`, and give the test file a name that ends in `.test.ts`.'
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
  Work in `~/lab/testing/cov`. Write a GitHub Actions workflow at `.github/workflows/ci.yml` that checks out the code, sets up Node, installs with `npm ci` and runs the test suite with `npx vitest run`. The run step must say `vitest run`, which runs once on any machine, not bare `vitest`.

  The check looks for `vitest run` in the workflow, and must print exactly:

  ```
  ok
  ```
setup: |
  mkdir -p /home/learner/lab/testing/cov
hints:
  - 'Workflows live under `.github/workflows/`, so create that folder first.'
  - 'The run step is `- run: npx vitest run`, which runs the suite once whether or not `CI` is set.'
  - 'A job needs `runs-on:` and a `steps:` list. Use `actions/checkout` and `actions/setup-node`.'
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
