---
id: a-test-runner
title: "A test runner"
summary: "A test runner finds your test files, runs them and reports what passed. The one worth learning for TypeScript is Vitest, because it runs a `.ts` test with no build step, strips the types as it loads each file and gives you a typed `expect`. This lesson writes a first `sum.test.ts`, runs it with `vitest run` and reads the summary line by line. Then it breaks the assertion on purpose to see the failure diff and the source line that it points at."
minutes: 24
objectives:
  - "Explain what a test runner does and why Vitest suits a TypeScript project"
  - "Write a test file with `test` and `expect` and run it with `vitest run`"
  - "Read the summary of a passing run, with the `Test Files` and `Tests` lines and the line for each file"
  - "Tell `vitest run`, the single pass for scripts and CI, apart from watch mode"
  - "Read a failure, with the assertion message, the diff of expected and received values and the pointer to the source line"
sources:
  - title: "Vitest: Getting Started"
    url: https://vitest.dev/guide/
  - title: "Vitest: Why Vitest"
    url: https://vitest.dev/guide/why.html
  - title: "Vitest: Test API reference"
    url: https://vitest.dev/api/
resources:
  - title: "Vitest: expect matchers"
    url: https://vitest.dev/api/expect.html
    kind: reference
    note: "Every built-in matcher, such as `toBe`, `toEqual` and `toThrow`, with a short example of each. It is the page to keep open while you write assertions."
  - title: "Vitest: Command Line Interface"
    url: https://vitest.dev/guide/cli.html
    kind: reference
    note: "The full list of flags for `vitest` and `vitest run`, such as reporters, filters, `--coverage` and `--typecheck`. Later lessons in this module use several of them."
---

## What a test runner is for

A test is a small program that runs your real code and checks the result against what you expected. A *test runner* is the tool that finds those programs, runs them and tells you which checks held and which broke. Without one, you would write a `main()` that calls every check and prints its own pass or fail. The runner is that scaffolding, done once and done well. It discovers the files, isolates each test, formats the report and sets its exit code, so that a CI job can tell a pass from a failure.

For a TypeScript project, the runner has to solve one extra problem. Your tests are written in `.ts`, and most runtimes do not run `.ts` directly. The old answer was to compile the whole project to JavaScript first and test the output, which is slow and puts a build between you and the code under test. Vitest takes the other route. It runs on Vite, which strips the types from each file as it loads it, the same idea that `tsx` uses, so it runs a `.ts` test with no build step. It uses ES modules natively, its typed `expect` turns a misspelled matcher into a type error, and its test API matches the one that Jest made familiar. That combination is why this module uses it.

In this course, Vitest is already installed and on your `PATH`, so you can run it from any lab folder. In a real project, you would add it with `npm install -D vitest` and run it through an npm script.

## A first test

A test needs something to test. Write a small module and a test file beside it.

```console runnable
$ mkdir -p ~/lab/testing/runner

$ cd ~/lab/testing/runner

$ cat > sum.ts <<'EOF'
export function sum(a: number, b: number): number {
  return a + b
}
EOF

$ cat > sum.test.ts <<'EOF'
import { test, expect } from "vitest"
import { sum } from "./sum.ts"

test("adds two numbers", () => {
  expect(sum(2, 3)).toBe(5)
})
EOF
```

These commands print nothing. Three parts of the test file are worth naming. `test(name, fn)` declares one test, a label and a function that runs it. `expect(actual)` wraps the value that you produced, and `.toBe(expected)` is the *matcher* that checks it. `toBe` is strict equality, the `===` of matchers. The import from `"vitest"` is where `test` and `expect` come from. The file is TypeScript, so that import is type-checked like any other, and so is the call to `sum`.

Now run it.

```console
$ vitest run

 RUN  v4.1.12 /home/learner/lab/testing/runner

 ✓ sum.test.ts (1 test) 2ms
   ✓ adds two numbers 1ms

 Test Files  1 passed (1)
      Tests  1 passed (1)
   Start at  15:35:18
   Duration  161ms (transform 23ms, setup 0ms, import 35ms, tests 2ms, environment 0ms)
```

`RUN  v4.1.12` names the version of Vitest, and the path after it is the root folder where it looks for tests. The `✓ sum.test.ts (1 test) 2ms` line is the result for the file, with a check mark, the number of tests in it and the time that they took. The line under it lists the test by name, `✓ adds two numbers`. Vitest lists each passing test only when the run has a single test file, and with more files it keeps one line for each file. `Test Files  1 passed (1)` counts files, so Vitest found one test file, and it passed. `Tests  1 passed (1)` counts single tests, one passed out of one in total. `Start at` is the clock time when the run began. `Duration` is the time of the whole run, and the parts in parentheses split it up. `transform` is the time spent turning TypeScript into JavaScript, `setup` runs setup files, `import` loads the test files, `tests` runs the tests, and `environment` prepares a test environment, such as a DOM for browser code. These times change on every run, so never assert on them.

You never named `sum.test.ts` on the command line. Vitest finds test files by their names. Any file that matches `*.test.ts` or `*.spec.ts`, or the `.js`, `.tsx` and similar variants, anywhere under the current folder, is collected. Name a file `sum.test.ts`, and it is a test. Name it `sum.ts`, and it is ordinary source. That convention is all the configuration that you need to start, and a run this simple needs no `vitest.config.ts`.

## `run` means run once

The subcommand matters. Plain `vitest`, with no `run`, starts *watch mode* in a terminal. It runs the tests once and then stays open, and it runs the affected tests again every time that you save a file. That is what you want while writing code, because the loop is instant and you never start anything by hand.

`vitest run` is the single pass. It runs every test once, prints the summary, exits and sets its exit code from the result, `0` if everything passed and `1` if anything failed. A CI job reads that exit code, so `vitest run` is the form that goes in a script and in a pipeline. Plain `vitest` watches only when a person can type at it. When the `CI` environment variable is set, as it is on most CI services, or when its input is not a terminal, it runs once, like `vitest run`. Still, `vitest run` says what you mean in every place. This module uses it throughout, because each example is a single deliberate pass.

```quiz
id: atr-run-vs-watch
question: "In a terminal, what is the difference between `vitest` and `vitest run`?"
options:
  - text: "`vitest` starts watch mode and stays open, and `vitest run` runs once, because only the single pass exits and sets its exit code from the result"
    correct: true
  - "`vitest` runs the tests, and `vitest run` only lists them, because `run` is a dry run"
  - "They behave the same, because `run` is an alias"
  - "`vitest run` watches, and `vitest` runs once, because `run` keeps the runner running"
explain: "In a terminal, plain `vitest` runs once and then watches for changes and runs again. `vitest run` is the single pass whose exit code, `0` on a pass and `1` on a failure, is what CI checks, so it is the form that you put in a script."
```

## Reading a failure

A passing test is quiet. The runner earns its keep when something breaks, so break it on purpose. Change the expected value to a wrong one.

```console
$ cat > sum.test.ts <<'EOF'
import { test, expect } from "vitest"
import { sum } from "./sum.ts"

test("adds two numbers", () => {
  expect(sum(2, 3)).toBe(6)
})
EOF

$ vitest run

 RUN  v4.1.12 /home/learner/lab/testing/runner

 ❯ sum.test.ts (1 test | 1 failed) 3ms
   × adds two numbers 3ms

⎯⎯⎯⎯⎯⎯⎯ Failed Tests 1 ⎯⎯⎯⎯⎯⎯⎯

 FAIL  sum.test.ts > adds two numbers
AssertionError: expected 5 to be 6 // Object.is equality

- Expected
+ Received

- 6
+ 5

 ❯ sum.test.ts:5:21
      3|
      4| test("adds two numbers", () => {
      5|   expect(sum(2, 3)).toBe(6)
       |                     ^
      6| })
      7|

⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯⎯[1/1]⎯


 Test Files  1 failed (1)
      Tests  1 failed (1)
   Start at  15:31:52
   Duration  76ms (transform 9ms, setup 0ms, import 13ms, tests 3ms, environment 0ms)
```

`cat` prints nothing. Every part of the report shortens the gap between "a test failed" and the line to fix. The file line now starts with `❯` and says `1 failed`, and `× adds two numbers` under it names the failing test. The block between the `Failed Tests 1` rule and the `[1/1]` rule is the report for failure 1 of 1. `FAIL  sum.test.ts > adds two numbers` names the file and the test. `AssertionError: expected 5 to be 6 // Object.is equality` states the failed comparison in words, and names the kind of equality that `toBe` uses. The `- Expected` and `+ Received` lines are the key for the diff below them. `- 6` is what you told `toBe` to expect, and `+ 5` is what the code produced. The minus is the expectation, and the plus is reality. `❯ sum.test.ts:5:21` means line 5, column 21, and the excerpt under it puts a caret under `toBe`, so you land on the right line without searching. The summary at the bottom says `failed`, and the run exits with code `1`. The rules made of `⎯` stretch with the width of the terminal, so yours may be longer.

Here the diff tells you that the test is wrong, not the code, because `sum(2, 3)` is `5`. Put the `5` back, and the passing summary returns. In real work, the diff usually points the other way, with a right expectation and wrong code, but you read it the same way every time. The expected value is on the minus line, the received value is on the plus line, and the source location is at the bottom.

```quiz
id: atr-diff-direction
question: "A failure shows `- Expected` with `- 10` and `+ Received` with `+ 7`. What produced 7?"
options:
  - text: "Your code, because `+ Received` is the value that it returned, and `- Expected` is what the assertion wanted"
    correct: true
  - "The assertion, because `+ Received` is the value that you passed to the matcher"
  - "Vitest, because the numbers are placeholders"
  - "The type checker, because it reports a type mismatch"
explain: "`Received`, the `+` line, is what your code produced. `Expected`, the `-` line, is the value that the matcher was told to check against. Here the code returned 7 where the test expected 10."
```

## Mistakes

```mistakes
- **Typing plain `vitest` when you mean one pass.** In a terminal, it starts watch mode and stays open. Vitest turns watching off when `CI` is set or when its input is not a terminal, so most pipelines survive it, but `vitest run` says what you mean everywhere.
- **Naming a test file without `.test` or `.spec`.** Vitest finds tests by file name, so `sumTests.ts` or `tests/sum.ts` does not match the default pattern and never runs. When no file matches at all, `vitest run` prints `No test files found, exiting with code 1`. Use `sum.test.ts`.
- **Reading the diff backwards.** `- Expected` is what you asked for, and `+ Received` is what the code produced. Fixing the wrong side is the most common way to waste a minute on a clear failure.
- **Asserting on timing or the `Start at` line.** `Duration` and `Start at` change on every run. Assert on values that your code controls, never on the bookkeeping of the runner.
- **Expecting `toBe` to compare objects.** `toBe` is `Object.is`, which compares objects by reference. Two objects that look equal fail `toBe`, and the next lesson introduces `toEqual` for comparing structure.
```

## Practice

```task
id: atr-first-test
title: Write and run a first passing test
goal: |
  Work in `~/lab/testing/first`. Create `strings.ts` that exports a function `shout(s: string): string`, which returns the string in upper case with a `"!"` appended, so `shout("hi")` is `"HI!"`. Then write `strings.test.ts`, which imports `shout`, imports `test` and `expect` from Vitest and asserts that `shout("hi")` is `"HI!"`.

  One check runs `vitest run`, looks for `Tests  1 passed` in its output and prints `ok`. The last runs `shout("hi")` with `tsx`, which must print exactly:

  ```
  HI!
  ```
setup: |
  mkdir -p /home/learner/lab/testing/first
hints:
  - 'The test file must be named `strings.test.ts`, so that Vitest finds it.'
  - 'Import from Vitest: `import { test, expect } from "vitest"`.'
  - 'Convert to upper case with `s.toUpperCase()`, then add the `"!"`.'
checks:
  - name: The suite runs and one test passes
    run: 'cd /home/learner/lab/testing/first && NO_COLOR=1 vitest run 2>&1 | grep -qE "Tests +1 passed" && echo ok'
    expect: ok
  - name: shout upper-cases and appends the bang
    run: 'cd /home/learner/lab/testing/first && printf ''import { shout } from "./strings.ts"\nconsole.log(shout("hi"))\n'' > _probe.ts && tsx _probe.ts'
    expect: 'HI!'
solution: |
  cd ~/lab/testing/first
  cat > strings.ts <<'EOF'
  export function shout(s: string): string {
    return s.toUpperCase() + "!"
  }
  EOF
  cat > strings.test.ts <<'EOF'
  import { test, expect } from "vitest"
  import { shout } from "./strings.ts"

  test("shouts a string", () => {
    expect(shout("hi")).toBe("HI!")
  })
  EOF
  vitest run
```

```task
id: atr-read-failure
title: Make a test fail and confirm the diff
goal: |
  Work in `~/lab/testing/fail`. Create `half.ts`, which exports `half(n: number): number` that returns `n / 2`. Write `half.test.ts`, which asserts that `half(10)` is `6`, a wrong expectation on purpose. Running `vitest run` must fail, with the assertion error that compares the real value `5` with the expected `6`.

  The check runs `vitest run`, looks for `expected 5 to be 6` in its output, and must print exactly:

  ```
  ok
  ```
setup: |
  mkdir -p /home/learner/lab/testing/fail
hints:
  - 'The code is correct, because `half(10)` is `5`. The expected value in the test is the wrong part.'
  - 'Vitest prints `expected 5 to be 6` for a failed `toBe`.'
  - 'A failing run also prints `Tests  1 failed (1)`.'
checks:
  - name: The run fails with the 5-versus-6 assertion error
    run: 'cd /home/learner/lab/testing/fail && NO_COLOR=1 vitest run 2>&1 | grep -qF "expected 5 to be 6" && echo ok'
    expect: ok
solution: |
  cd ~/lab/testing/fail
  cat > half.ts <<'EOF'
  export function half(n: number): number {
    return n / 2
  }
  EOF
  cat > half.test.ts <<'EOF'
  import { test, expect } from "vitest"
  import { half } from "./half.ts"

  test("halves a number", () => {
    expect(half(10)).toBe(6)
  })
  EOF
  vitest run
```
