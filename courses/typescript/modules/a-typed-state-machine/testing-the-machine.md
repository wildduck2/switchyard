---
id: testing-the-machine
title: "Testing the machine"
summary: "A state machine deserves two kinds of test, and this capstone writes both against the finished document-review machine. Tests in Vitest drive the interpreter at runtime and assert that legal events move it, that an event with no rule leaves it in place, that a guard blocks and that an action updates the context. Type-level tests put `@ts-expect-error` over calls to the typed transition table to assert that illegal transitions do not compile, which no test at runtime can check. The lesson proves that those type tests fire by making one illegal transition legal and watching `tsc` report the directive that is now unused. The result is a project in which `vitest run` and `tsc --noEmit` together cover the behavior and the whole promise that the types make."
minutes: 28
objectives:
  - "Lay out a project with a tsconfig, the typed table and the interpreter"
  - "Write Vitest tests for legal moves, events with no rule, blocked guards and actions"
  - "Assert with `@ts-expect-error` that illegal transitions do not compile"
  - "Run `tsc --noEmit` as a type-level test beside `vitest run`"
  - "Prove that a type test fires by making an illegal transition legal and reading TS2578"
sources:
  - title: "Vitest: Getting Started"
    url: https://vitest.dev/guide/
  - title: "TypeScript 3.9 release notes: // @ts-expect-error comments"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-3-9.html#-ts-expect-error-comments
  - title: "Vitest: Test API"
    url: https://vitest.dev/api/
resources:
  - title: "Vitest: expect"
    url: https://vitest.dev/api/expect.html
    kind: reference
    note: "The assertion methods that the behavior tests use, such as `toBe` for the state and the context after a transition."
  - title: "TSConfig Reference: noEmit"
    url: https://www.typescriptlang.org/tsconfig/#noEmit
    kind: reference
    note: "Why `tsc --noEmit` is the right command for a type-level test. It checks types and reports errors without writing any JavaScript."
---

## Two kinds of test

The machine makes two kinds of promise, so it takes two kinds of test. The first is about behavior. Submitting a draft moves it to review, a guard blocks the approval of an empty title, and the revise action adds one to the count. That is ordinary testing at runtime, where you build a machine, send an event and assert on the result, and Vitest does it, as [[testing]] covers.

The second promise is the one that this whole module was built for, that an illegal transition does not compile. No test at runtime can check that, because code that fails to compile never runs. The tool that checks it is the compiler itself, and `@ts-expect-error` turns the claim that a line must be a type error into an assertion that `tsc` enforces. A finished machine wants both, `vitest run` for the behavior and `tsc --noEmit` for the promise about types.

## The project

The pieces from the earlier lessons go into one folder. The typed transition table serves the type-level tests, and the interpreter serves the behavior tests. A `tsconfig.json` lets a bare `tsc` check the whole project at once.

```console runnable
$ mkdir -p ~/lab/state-machine/app

$ cd ~/lab/state-machine/app

$ cat > tsconfig.json <<'EOF'
{
  "compilerOptions": {
    "strict": true,
    "module": "nodenext",
    "target": "esnext",
    "allowImportingTsExtensions": true,
    "noEmit": true
  }
}
EOF

$ cat > graph.ts <<'EOF'
// The legal transitions, encoded in a type. For each state, the events that
// it accepts and the state that each one leads to.
export type Graph = {
  draft: { submit: "inReview" }
  inReview: { approve: "approved"; reject: "rejected" }
  approved: { publish: "published" }
  rejected: { revise: "draft" }
  published: {}
}

export const graph: Graph = {
  draft: { submit: "inReview" },
  inReview: { approve: "approved", reject: "rejected" },
  approved: { publish: "published" },
  rejected: { revise: "draft" },
  published: {},
}

export function go<S extends keyof Graph, E extends keyof Graph[S]>(
  state: S,
  event: E,
): Graph[S][E] {
  return graph[state][event]
}
EOF

$ cat > machine.ts <<'EOF'
export type MachineState =
  | "draft"
  | "inReview"
  | "approved"
  | "rejected"
  | "published"

export type MachineEvent =
  | { type: "submit" }
  | { type: "approve"; by: string }
  | { type: "reject"; reason: string }
  | { type: "revise" }
  | { type: "publish" }

export type Context = {
  title: string
  revisions: number
  approvedBy: string | null
}

export type Guard = (ctx: Context, event: MachineEvent) => boolean
export type Action = (ctx: Context, event: MachineEvent) => Context

export type Rule = { target: MachineState; guard?: Guard; action?: Action }

export type Config = {
  [S in MachineState]?: { [E in MachineEvent["type"]]?: Rule }
}

export type Machine = { state: MachineState; context: Context }

export const config: Config = {
  draft: { submit: { target: "inReview" } },
  inReview: {
    approve: {
      target: "approved",
      guard: (ctx) => ctx.title.trim().length > 0,
      action: (ctx, event) =>
        event.type === "approve" ? { ...ctx, approvedBy: event.by } : ctx,
    },
    reject: { target: "rejected" },
  },
  rejected: {
    revise: {
      target: "draft",
      action: (ctx) => ({ ...ctx, revisions: ctx.revisions + 1 }),
    },
  },
  approved: { publish: { target: "published" } },
}

export function send(machine: Machine, event: MachineEvent): Machine {
  const rule = config[machine.state]?.[event.type]
  if (!rule) return machine
  if (rule.guard && !rule.guard(machine.context, event)) return machine
  const context = rule.action ? rule.action(machine.context, event) : machine.context
  return { state: rule.target, context }
}
EOF
```

These commands print nothing.

- `tsconfig.json` lets `tsc --noEmit` check every file in the folder in one pass. `allowImportingTsExtensions` lets the files import each other with a `.ts` extension. It needs `noEmit` beside it, or `tsc` refuses the tsconfig with TS5096.
- `graph.ts` is the table as a type, with the generic `go` that reads it, the same pattern as `send` in the lesson on encoding allowed transitions.
- `machine.ts` is the interpreter with its guards and actions, from the lesson on guards and actions.

The two files are two representations of the same machine, which is exactly what makes both kinds of test possible.

## Behavior tests with Vitest

The behavior tests drive `send` and assert on the machine that it returns. Each test names the property that it checks.

```console runnable
$ cat > machine.test.ts <<'EOF'
import { test, expect } from "vitest"
import { send, type Machine } from "./machine.ts"

const fresh = (): Machine => ({
  state: "draft",
  context: { title: "Q4 report", revisions: 0, approvedBy: null },
})

test("a legal event moves the machine", () => {
  const next = send(fresh(), { type: "submit" })
  expect(next.state).toBe("inReview")
})

test("an event with no rule leaves the machine unchanged", () => {
  const next = send(fresh(), { type: "publish" })
  expect(next.state).toBe("draft")
})

test("a guard blocks a transition when its condition is false", () => {
  const blank: Machine = {
    state: "inReview",
    context: { title: "   ", revisions: 0, approvedBy: null },
  }
  const next = send(blank, { type: "approve", by: "ada" })
  expect(next.state).toBe("inReview")
  expect(next.context.approvedBy).toBe(null)
})

test("an action updates the context", () => {
  const rejected: Machine = {
    state: "rejected",
    context: { title: "Q4 report", revisions: 2, approvedBy: null },
  }
  const next = send(rejected, { type: "revise" })
  expect(next.state).toBe("draft")
  expect(next.context.revisions).toBe(3)
})

test("the happy path runs to published", () => {
  let m = fresh()
  m = send(m, { type: "submit" })
  m = send(m, { type: "approve", by: "ada" })
  m = send(m, { type: "publish" })
  expect(m.state).toBe("published")
  expect(m.context.approvedBy).toBe("ada")
})
EOF
```

This command prints nothing. The verbose reporter of Vitest prints each test by name.

```console
$ vitest run --reporter=verbose

 RUN  v4.1.12 /home/learner/lab/state-machine/app

 ✓ machine.test.ts > a legal event moves the machine 1ms
 ✓ machine.test.ts > an event with no rule leaves the machine unchanged 0ms
 ✓ machine.test.ts > a guard blocks a transition when its condition is false 0ms
 ✓ machine.test.ts > an action updates the context 0ms
 ✓ machine.test.ts > the happy path runs to published 0ms

 Test Files  1 passed (1)
      Tests  5 passed (5)
   Start at  20:12:35
   Duration  90ms (transform 24ms, setup 0ms, import 29ms, tests 1ms, environment 0ms)
```

Read it from the top.

- `RUN  v4.1.12` names the version of Vitest, and the path after it is the folder where it looks for test files.
- Each `✓` line is one test that passed. It names the file, then `>` and the name of the test, which is the first argument of its `test` call, and ends with the time that the test took.
- `Test Files  1 passed (1)` counts files, and `Tests  5 passed (5)` counts tests.
- `Start at` and `Duration` change on every run, so never assert on them.

Each test covers one piece of the interpreter. They check a legal move, the no-op for an event with no rule, a guard blocking the approval of an empty title while `approvedBy` stays `null`, an action adding one to `revisions` and the full path from draft to published. These are the behaviors that a refactor of `send` must not break.

## Type-level tests with `@ts-expect-error`

Behavior tests cannot express that a transition must not compile, because a line that does not compile cannot sit in a test that runs. The assertion lives in a comment instead. `@ts-expect-error` tells the compiler that the next line is expected to have an error. If it does, the directive is satisfied and `tsc` stays quiet. If the next line is fine, `tsc` reports the directive as unused. So a file of illegal transitions, each under a directive, is a test that passes exactly when every transition is still illegal.

`illegal.ts` holds three illegal calls and two legal ones.

```console runnable
$ cat > illegal.ts <<'EOF'
import { go } from "./graph.ts"

// Each call below is an illegal transition, and the directive above it says
// that the next line must not compile. tsc passes only while every one of
// them is still a type error.

// @ts-expect-error published accepts no events
go("published", "submit")

// @ts-expect-error draft has no "publish" event
go("draft", "publish")

// @ts-expect-error "approve" belongs to inReview, not draft
go("draft", "approve")

// These calls are legal, so they compile with no directive.
const a: "inReview" = go("draft", "submit")
const b: "approved" = go("inReview", "approve")
EOF

$ tsc --noEmit
```

These commands print nothing. The folder has a `tsconfig.json`, so `tsc --noEmit` checks every file in it, `graph.ts`, `machine.ts`, the test file and `illegal.ts`. Every `@ts-expect-error` found the error that it expected, and the two legal calls at the bottom compiled with the exact literal types `"inReview"` and `"approved"`. The type-level test passes. In a real project you run both `vitest run` and `tsc --noEmit`, and a change is good only when both pass.

## Proving the type test fires

A test that you have never seen fail is not yet a test. The way to trust `illegal.ts` is to make one of its illegal transitions legal and watch the check break. The commands below save `graph.ts`, write a version that adds `publish` to the `draft` state in both the `Graph` type and the `graph` value, run the check and then put the original back.

```console runnable
$ cp graph.ts graph.ts.bak

$ cat > graph.ts <<'EOF'
// The legal transitions, encoded in a type. For each state, the events that
// it accepts and the state that each one leads to.
export type Graph = {
  draft: { submit: "inReview"; publish: "published" }
  inReview: { approve: "approved"; reject: "rejected" }
  approved: { publish: "published" }
  rejected: { revise: "draft" }
  published: {}
}

export const graph: Graph = {
  draft: { submit: "inReview", publish: "published" },
  inReview: { approve: "approved", reject: "rejected" },
  approved: { publish: "published" },
  rejected: { revise: "draft" },
  published: {},
}

export function go<S extends keyof Graph, E extends keyof Graph[S]>(
  state: S,
  event: E,
): Graph[S][E] {
  return graph[state][event]
}
EOF

$ tsc --noEmit
illegal.ts(10,1): error TS2578: Unused '@ts-expect-error' directive.

$ mv graph.ts.bak graph.ts

$ tsc --noEmit
```

With `publish` in the table, `go("draft", "publish")` compiles, so the directive above it has nothing left to catch. TS2578 points at line 10, column 1, the directive `// @ts-expect-error draft has no "publish" event`, and says that it is unused. The transition that it guarded became legal, so the type-level test failed, loudly and at the exact line. `mv` puts the original `graph.ts` back, and the last `tsc --noEmit` prints nothing again.

That is the whole value of `@ts-expect-error` over a plain comment. A comment that says a line should not compile is a wish, while the directive is checked on every build.

```quiz
id: tm-two-commands
question: "Why does a finished state machine need both `vitest run` and `tsc --noEmit` in its test suite?"
options:
  - text: "Each covers a different promise, because `vitest run` checks the behavior at runtime, that events move the machine and that guards and actions work, while `tsc --noEmit` checks that illegal transitions do not compile, which no test at runtime can verify"
    correct: true
  - "They are the same check run twice, because redundancy catches flaky tests"
  - "`vitest run` cannot import `.ts` files, because it needs `tsc` to compile them first"
  - "`tsc --noEmit` runs the tests faster, because it skips Vitest"
explain: "The two commands cover different promises. Vitest exercises the code that runs. `tsc --noEmit` exercises the types, including the `@ts-expect-error` assertions that illegal transitions are rejected. Code that fails to compile never runs, so only the compiler can test that guarantee."
```

```quiz
id: tm-ts2578
question: "An `@ts-expect-error` sits above a transition that used to be illegal. You change the machine, so that transition is now legal. What happens on the next `tsc --noEmit`?"
options:
  - text: "`tsc` reports TS2578, `Unused '@ts-expect-error' directive`, on the line of the directive, because the line below it no longer has an error to catch, so the type-level test fails"
    correct: true
  - "Nothing happens, because the directive silently allows the line that is now legal"
  - "`tsc` deletes the directive, because an unused directive is cleaned up automatically"
  - "The behavior tests fail instead, because Vitest reads the directives"
explain: "`@ts-expect-error` requires the next line to be an error. When that line becomes valid, the directive has nothing to suppress, and `tsc` flags it as unused with TS2578. That is what makes the directive a real test, because it fails when the illegal transition that it guards becomes legal."
```

## Mistakes

```mistakes
- **Relying only on tests at runtime.** They cannot check that an illegal transition fails to compile, because that code would not build. Add `tsc --noEmit` over a file of `@ts-expect-error` assertions, and run it in CI next to the unit tests.
- **Using `@ts-ignore` instead of `@ts-expect-error`.** `@ts-ignore` suppresses an error when there is one and says nothing when there is not, so it never fails. `@ts-expect-error` fails when the expected error disappears, so it is the one that works as a test.
- **Putting code between the directive and its target.** `@ts-expect-error` skips blank lines and comment lines, and applies to the next line of code. Put any other statement in between, and the directive lands on that statement instead. `tsc` then reports TS2578 for the directive and the real error on the illegal line. Keep the directive directly above the line that it guards.
- **Writing an illegal call that fails for a different reason than intended.** A typo can make a line fail for an unrelated reason, so the directive passes while testing nothing. Keep each illegal line to one clearly illegal transition, and add a legal call nearby to confirm that the legal case still compiles.
- **Forgetting to run the type-check at all.** A passing `vitest run` feels like done, but it leaves the promise about types unchecked. The machine is fully tested only when `tsc --noEmit` passes too.
```

## Practice

```task
id: tm-lamp-both
title: Test a lamp with runtime and type-level tests
goal: |
  Work in `~/lab/state-machine/app-lamp`. Build a lamp with two states, and
  test it with both kinds of test.

  - `tsconfig.json` sets `strict`, `module: "nodenext"`,
    `target: "esnext"`, `allowImportingTsExtensions: true` and
    `noEmit: true`.
  - `lamp.ts` exports a `Graph` type and a value of it, in which `off`
    accepts `toggle`, leading to `"on"`, and `on` accepts `toggle`, leading
    to `"off"`. It also exports a generic
    `go<S extends keyof Graph, E extends keyof Graph[S]>(state, event): Graph[S][E]`.
  - `lamp.test.ts` is a Vitest file with two tests, that
    `go("off", "toggle")` is `"on"` and that `go("on", "toggle")` is
    `"off"`.
  - `illegal.ts` imports `go` and puts `// @ts-expect-error` above the line
    `go("off", "flip")`. That asserts that the call does not compile,
    because there is no `flip` event.

  The first check runs `vitest run` and prints `pass` when the output
  contains `2 passed`. The second runs `tsc --noEmit` in the folder and
  prints `clean` when the output has no `error TS` line. The third checks
  that `illegal.ts` contains `@ts-expect-error`.
setup: |
  mkdir -p /home/learner/lab/state-machine/app-lamp
hints:
  - 'The `Graph` is `{ off: { toggle: "on" }; on: { toggle: "off" } }`, with a matching value annotated `: Graph`.'
  - 'A Vitest test reads `expect(go("off", "toggle")).toBe("on")`.'
  - 'With a tsconfig present, run the type-level test as a bare `tsc --noEmit`, which checks every file in the folder, `illegal.ts` included.'
checks:
  - name: The runtime tests pass under Vitest
    run: 'cd /home/learner/lab/state-machine/app-lamp && NO_COLOR=1 vitest run 2>&1 | grep -q "2 passed" && echo pass || echo fail'
    expect: pass
  - name: The illegal transition does not compile, so the type-level test passes
    run: 'cd /home/learner/lab/state-machine/app-lamp && tsc --noEmit 2>&1 | grep -qE "error TS" && echo errors || echo clean'
    expect: clean
  - name: The type-level test uses an @ts-expect-error assertion
    run: 'cd /home/learner/lab/state-machine/app-lamp && grep -q "@ts-expect-error" illegal.ts && echo ok'
    expect: ok
solution: |
  mkdir -p ~/lab/state-machine/app-lamp
  cd ~/lab/state-machine/app-lamp
  cat > tsconfig.json <<'EOF'
  {
    "compilerOptions": {
      "strict": true,
      "module": "nodenext",
      "target": "esnext",
      "allowImportingTsExtensions": true,
      "noEmit": true
    }
  }
  EOF
  cat > lamp.ts <<'EOF'
  export type Graph = {
    off: { toggle: "on" }
    on: { toggle: "off" }
  }
  export const graph: Graph = {
    off: { toggle: "on" },
    on: { toggle: "off" },
  }
  export function go<S extends keyof Graph, E extends keyof Graph[S]>(
    state: S,
    event: E,
  ): Graph[S][E] {
    return graph[state][event]
  }
  EOF
  cat > lamp.test.ts <<'EOF'
  import { test, expect } from "vitest"
  import { go } from "./lamp.ts"

  test("toggling off turns it on", () => {
    expect(go("off", "toggle")).toBe("on")
  })

  test("toggling on turns it off", () => {
    expect(go("on", "toggle")).toBe("off")
  })
  EOF
  cat > illegal.ts <<'EOF'
  import { go } from "./lamp.ts"

  // @ts-expect-error off accepts only "toggle", never "flip"
  go("off", "flip")
  EOF
  vitest run
  tsc --noEmit
```
