---
id: a-test-runner
title: "A test runner"
summary: "A test runner finds your test files, runs them, and reports what passed — and the one worth learning for TypeScript is Vitest, because it runs a `.ts` test with no build step, strips the types with esbuild the way `tsx` does, and gives you a typed `expect`. This lesson writes a first `sum.test.ts`, runs it with `vitest run`, reads the pass summary line by line, then breaks the assertion on purpose to see the failure diff and the exact source line it points at."
minutes: 24
objectives:
  - "Explain what a test runner does and why Vitest suits a TypeScript project"
  - "Write a test file with `test` and `expect` and run it with `vitest run`"
  - "Read the pass summary: `Test Files`, `Tests`, and the per-file line"
  - "Tell `vitest run` (one pass, for CI) apart from the default watch mode"
  - "Read a failure: the assertion message, the `- Expected / + Received` diff, and the pointer to the source line"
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
    note: "Every built-in matcher — `toBe`, `toEqual`, `toThrow` and the rest — with a short example of each. The lookup you reach for while writing assertions."
  - title: "Vitest: Command Line Interface"
    url: https://vitest.dev/guide/cli.html
    kind: reference
    note: "The full flag list for `vitest` and `vitest run`: reporters, filters, `--coverage`, `--typecheck`. Later lessons in this module use several of these."
---

## What a test runner is for

A test is a small program that runs your real code and checks the result against what you expected. A **test runner** is the tool that finds those programs, runs them, and tells you which checks held and which broke. Without one you would write a `main()` that calls every check and prints its own pass/fail; the runner is that scaffolding, done once and done well — it discovers the files, isolates each test, formats the report, and sets its exit code so a CI job can tell pass from fail.

For a TypeScript project the runner has to solve one extra problem: your tests are written in `.ts`, and most runtimes do not execute `.ts` directly. The old answer was to compile the whole project to JavaScript first and test the output, which is slow and puts a build between you and the thing you are testing. **Vitest** takes the other route — it strips the types with esbuild on the fly, the same trick `tsx` uses, so it runs a `.ts` test with no build step. It is ESM-native, it gives you a typed `expect` so a wrong matcher is a compile error, and its test API matches the one Jest made familiar. That combination is why this module uses it.

In this course Vitest is already installed and on your `PATH`, so you can run it from any lab folder. In a real project you would add it yourself with `npm install -D vitest` and run it through an npm script.

## A first test

A test needs something to test. Write a tiny module and a test file beside it:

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

Three things are worth naming. `test(name, fn)` declares one test: a label and a function that runs it. `expect(actual)` wraps the value you produced, and `.toBe(expected)` is the **matcher** that checks it — `toBe` is strict equality, the `===` of matchers. And the import `from "vitest"` is where `test` and `expect` come from; because the file is TypeScript, that import is type-checked like any other, and so is the call to `sum`.

Now run it:

```console
$ vitest run

 RUN  v4.1.12 ~/lab/testing/runner

 ✓ sum.test.ts (1 test) 4ms

 Test Files  1 passed (1)
      Tests  1 passed (1)
   Start at  13:45:14
   Duration  397ms
```

Read the summary from the bottom up. **`Tests  1 passed (1)`** counts individual tests: one ran, one passed, one in total. **`Test Files  1 passed (1)`** counts files: Vitest discovered one test file and it passed. The **`✓ sum.test.ts (1 test)`** line is the per-file result, with a green check and the number of tests it held. `Start at` and `Duration` are timing, and they change every run — never anything to assert on.

You never named `sum.test.ts` on the command line. Vitest **discovers** test files by their name: anything matching `*.test.ts`, `*.spec.ts` (and the `.js`/`.tsx` variants) anywhere under the current directory is collected automatically. Name a file `sum.test.ts` and it is a test; name it `sum.ts` and it is ordinary source. That convention is the whole configuration you need to get started — no `vitest.config.ts` is required for a run this simple.

## `run` means run once

The subcommand matters. Plain `vitest`, with no `run`, starts **watch mode**: it runs the tests once and then stays open, re-running the affected tests every time you save a file. That is what you want while writing code — the loop is instant and you never re-invoke anything.

`vitest run` is the one-shot form: it runs every test once, prints the summary, exits, and sets its exit code from the result — `0` if everything passed, non-zero if anything failed. That exit code is what a CI job reads, so `vitest run` is the form you put in a script and in a pipeline. This module uses `vitest run` throughout, because each example is a single deliberate pass.

```quiz
id: atr-run-vs-watch
question: "What is the difference between `vitest` and `vitest run`?"
options:
  - text: "`vitest` starts watch mode and stays open; `vitest run` runs once, exits, and sets its exit code from the result"
    correct: true
  - "`vitest` runs the tests; `vitest run` only lists them without running"
  - "They are aliases for the same behaviour"
  - "`vitest run` runs in watch mode; `vitest` runs once"
explain: "Plain `vitest` runs once then watches for file changes and re-runs. `vitest run` is the single-pass form whose exit code (0 on pass, non-zero on failure) is what CI checks, so it is the one you script."
```

## Reading a failure

A passing test is quiet. The runner earns its keep when something breaks, so break it on purpose — change the expected value to a wrong one:

```console
$ cat > sum.test.ts <<'EOF'
import { test, expect } from "vitest"
import { sum } from "./sum.ts"

test("adds two numbers", () => {
  expect(sum(2, 3)).toBe(6)
})
EOF

$ vitest run

 ❯ sum.test.ts (1 test | 1 failed) 16ms
   × adds two numbers 14ms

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

 Test Files  1 failed (1)
      Tests  1 failed (1)
```

Every part of that report is there to shorten the gap between "a test failed" and "here is the line to fix." `× adds two numbers` names the failing test with a red cross. `AssertionError: expected 5 to be 6` states the comparison that failed in words. The **`- Expected / + Received`** block is the diff: `- 6` is what you told `toBe` to expect, `+ 5` is what the code actually produced — the minus is the expectation, the plus is reality. And `sum.test.ts:5:21` with the caret under the assertion points at the exact column where the check sits, so you land on the right line without searching.

Here the diff tells you the test is wrong, not the code: `sum(2, 3)` really is `5`. Put the `5` back and the green summary returns. In real work the diff usually points the other way — the expectation is right and the code is wrong — but you read it the same way every time: expected on the minus line, received on the plus line, source location at the bottom.

```quiz
id: atr-diff-direction
question: "A failure shows `- Expected` with `- 10` and `+ Received` with `+ 7`. What produced 7?"
options:
  - text: "Your code — `+ Received` is the actual value it returned; `- Expected` is what the assertion wanted"
    correct: true
  - "The assertion — `+ Received` is the value you passed to the matcher"
  - "Vitest, as a placeholder; the numbers are not meaningful"
  - "The type checker, reporting a type mismatch"
explain: "`Received` (the `+` line) is what your code actually produced; `Expected` (the `-` line) is the value the matcher was told to check against. Here the code returned 7 where the test expected 10."
```

## Mistakes

```mistakes
- **Running plain `vitest` in a script or CI job.** It starts watch mode and never exits, so the job hangs until it is killed. Scripts and pipelines use `vitest run`.
- **Naming a test file without `.test` or `.spec`.** Vitest discovers tests by filename; `sumTests.ts` or `tests/sum.ts` is not matched by the default pattern and silently never runs. Use `sum.test.ts`.
- **Reading the diff backwards.** `- Expected` is what you asked for, `+ Received` is what the code produced. Fixing the wrong side is the most common way to waste a minute on a clear failure.
- **Asserting on timing or the `Start at` line.** `Duration` and `Start at` change every run. Assert on values your code controls, never on the runner's own bookkeeping.
- **Expecting `toBe` to compare objects.** `toBe` is `Object.is` — reference identity for objects. Two equal-looking objects fail `toBe`; the next lesson introduces `toEqual` for structural comparison.
```

## Practice

```task
id: atr-first-test
title: Write and run a first passing test
goal: |
  Work in `~/lab/testing/first`. Create `strings.ts` that exports a function `shout(s: string): string` returning the string upper-cased with a `"!"` appended — so `shout("hi")` is `"HI!"`. Then write `strings.test.ts` that imports `shout` and `test`/`expect` from Vitest and asserts `shout("hi")` is `"HI!"`.

  Running `vitest run` must report one passing test.
setup: |
  mkdir -p /home/learner/lab/testing/first
hints:
  - 'The test file must be named `strings.test.ts` so Vitest discovers it.'
  - 'Import from Vitest: `import { test, expect } from "vitest"`.'
  - 'Upper-case with `s.toUpperCase()`, then add the `"!"`.'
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
  Work in `~/lab/testing/fail`. Create `half.ts` exporting `half(n: number): number` that returns `n / 2`. Write `half.test.ts` that asserts `half(10)` is `6` — a deliberately wrong expectation.

  Running `vitest run` must FAIL, and its output must contain the assertion error comparing the real value `5` against the expected `6`.
setup: |
  mkdir -p /home/learner/lab/testing/fail
hints:
  - 'The code is correct (`half(10)` is `5`); it is the test''s expected value that is wrong.'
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
