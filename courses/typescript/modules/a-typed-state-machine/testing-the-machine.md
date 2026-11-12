---
id: testing-the-machine
title: "Testing the machine"
summary: "A state machine deserves two kinds of test, and this capstone writes both against the finished document-review machine. Runtime tests in Vitest drive the interpreter and assert that legal events move it, an eventless state stays put, a guard blocks, and an action updates the context. Type-level tests use `@ts-expect-error` over the typed transition table to assert that illegal transitions do not compile — a thing no runtime test can check — and the lesson proves those type tests actually fire by making one illegal transition legal and watching `tsc` report the now-unused directive. The result is a project where `vitest run` and `tsc --noEmit` together cover behaviour and the machine's whole type-level promise."
minutes: 28
objectives:
  - "Lay out a project with a tsconfig, the typed table, and the runtime interpreter"
  - "Write Vitest tests for legal moves, no-op events, blocked guards, and actions"
  - "Assert illegal transitions do not compile with `@ts-expect-error`"
  - "Run `tsc --noEmit` as a type-level test alongside `vitest run`"
  - "Prove a type test fires by making an illegal transition legal and reading TS2578"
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
    note: "The assertion methods the behaviour tests use — `toBe` for the state and context values after a transition."
  - title: "TSConfig Reference: noEmit"
    url: https://www.typescriptlang.org/tsconfig/#noEmit
    kind: reference
    note: "Why `tsc --noEmit` is the right command for a type-level test — it checks types and reports errors without producing any JavaScript."
---

## Two kinds of test

The machine makes two kinds of promise, so it takes two kinds of test. The first is about **behaviour**: submitting a draft moves it to review, a guard with an empty title blocks approval, the revise action bumps the count. That is ordinary runtime testing — construct a machine, send an event, assert on the result — and Vitest does it, as `[[testing]]` covers.

The second promise is the one this whole module was built for: an **illegal transition does not compile**. No runtime test can check that, because code that fails to compile never runs. The tool that checks it is the compiler itself, and `@ts-expect-error` turns "this line must be a type error" into an assertion `tsc` enforces. A finished machine wants both: `vitest run` for behaviour, `tsc --noEmit` for the type-level invariant.

## The project

We assemble the pieces from the earlier lessons into one folder: the typed transition table (for the type-level tests) and the runtime interpreter (for the behaviour tests), under a `tsconfig.json` so a bare `tsc` checks the whole project at once.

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
// The legal transitions, encoded in a type: for each state, the events it
// accepts and the state each one leads to.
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

The `tsconfig.json` is what lets `tsc --noEmit` check every file in the folder in one pass, reading `.ts` imports because of `allowImportingTsExtensions`. `graph.ts` is the type-level table and `machine.ts` the runtime interpreter — two representations of the same machine, which is exactly what makes both test strategies available.

## Behaviour tests with Vitest

The behaviour tests drive `send` and assert on the machine it returns. Each test names the property it checks:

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

Run them with Vitest's verbose reporter so each test prints by name:

```console
$ vitest run --reporter=verbose
 RUN  v4.1.12 /home/learner/lab/state-machine/app
 ✓ machine.test.ts > a legal event moves the machine 2ms
 ✓ machine.test.ts > an event with no rule leaves the machine unchanged 0ms
 ✓ machine.test.ts > a guard blocks a transition when its condition is false 0ms
 ✓ machine.test.ts > an action updates the context 0ms
 ✓ machine.test.ts > the happy path runs to published 0ms

 Test Files  1 passed (1)
      Tests  5 passed (5)
```

Five green checks. Each test covers one piece of the interpreter: a legal move, the no-op for an event with no rule, a guard blocking an empty-title approval (and leaving `approvedBy` null), an action incrementing `revisions`, and the full draft-to-published path. These are the behaviours a refactor of `send` must not break — `[[testing]]` is where the Vitest patterns come from.

## Type-level tests with `@ts-expect-error`

Behaviour tests cannot express "this transition must not compile," because an uncompilable line cannot be put in a test that runs. The assertion lives in a comment instead. `@ts-expect-error` tells the compiler the **next line is expected to have an error**: if it does, the directive is satisfied and `tsc` stays quiet; if the next line is actually fine, `tsc` reports the directive as unused. So a file of illegal transitions, each under a directive, is a test that passes exactly when every transition is still illegal:

```console runnable
$ cat > illegal.ts <<'EOF'
import { go } from "./graph.ts"

// Each line below is an ILLEGAL transition. The @ts-expect-error says "the
// next line must not compile" — so `tsc` passes only if every one is really
// a type error. Add the transition to Graph and the matching check here
// starts failing, which is exactly what you want a test to do.

// @ts-expect-error published accepts no events
go("published", "submit")

// @ts-expect-error draft has no "publish" event
go("draft", "publish")

// @ts-expect-error "approve" belongs to inReview, not draft
go("draft", "approve")

// These are legal, so they must compile with no directive.
const a: "inReview" = go("draft", "submit")
const b: "approved" = go("inReview", "approve")
void a
void b
EOF
```

Now a plain type-check is the type-level test. Because the folder has a `tsconfig.json`, `tsc --noEmit` checks every file — `graph.ts`, `machine.ts`, the test file, and `illegal.ts`:

```console
$ tsc --noEmit
```

No output: every `@ts-expect-error` found the error it expected, and the two legal calls at the bottom compiled with the exact literal types `"inReview"` and `"approved"`. The type-level test passes. In a real project you run both commands — `vitest run` and `tsc --noEmit` — and a change is good only when both are green.

## Proving the type test fires

A test you have never seen fail is not yet a test. The way to trust `illegal.ts` is to make one of its illegal transitions *legal* and watch the check break. Suppose you add `publish` to the `draft` state — in both the `Graph` type and the `graph` value — so that `go("draft", "publish")` now compiles. The directive above it has nothing left to catch:

```console
$ tsc --noEmit
illegal.ts(11,1): error TS2578: Unused '@ts-expect-error' directive.
```

**TS2578** points at line 11 — the `// @ts-expect-error draft has no "publish" event` directive — and says it is unused. The transition it was guarding became legal, so the type-level test failed, loudly and at the exact line. That is the whole value of `@ts-expect-error` over a plain comment: a comment that says "this should not compile" is a wish, while the directive is checked on every build. Undo the change and `tsc --noEmit` is silent again.

```quiz
id: tm-two-commands
question: "Why does a finished state machine need both `vitest run` and `tsc --noEmit` in its test suite?"
options:
  - text: "`vitest run` checks runtime behaviour — that events move the machine and guards and actions work — while `tsc --noEmit` checks the type-level invariant that illegal transitions do not compile, which no runtime test can verify"
    correct: true
  - "They are the same check run twice for redundancy"
  - "`vitest run` cannot import `.ts` files, so `tsc` is needed to compile first"
  - "`tsc --noEmit` runs the tests faster than Vitest"
explain: "The two commands cover different promises. Vitest exercises the code that runs; `tsc --noEmit` exercises the types, including the `@ts-expect-error` assertions that illegal transitions are rejected. Code that fails to compile never runs, so only the compiler can test the type-level guarantee."
```

```quiz
id: tm-ts2578
question: "An `@ts-expect-error` sits above a transition that used to be illegal. You change the machine so that transition is now legal. What happens on the next `tsc --noEmit`?"
options:
  - text: "`tsc` reports TS2578 'Unused @ts-expect-error directive' at the directive's line, because the line below it no longer has an error for the directive to catch — so the type-level test fails"
    correct: true
  - "Nothing — the directive silently allows the now-legal line"
  - "`tsc` deletes the directive automatically"
  - "The behaviour tests fail instead"
explain: "`@ts-expect-error` requires the next line to be an error. When that line becomes valid, the directive has nothing to suppress and `tsc` flags it as unused (TS2578). That is what makes the directive a real test: it fails when the illegal transition it guards becomes legal."
```

## Mistakes

```mistakes
- **Relying only on runtime tests.** They cannot check that an illegal transition fails to compile — the code would not build. Add `tsc --noEmit` over a file of `@ts-expect-error` assertions and run it in CI next to the unit tests.
- **Using `@ts-ignore` instead of `@ts-expect-error`.** `@ts-ignore` suppresses an error if there is one and says nothing if there is not, so it never fails. `@ts-expect-error` fails when the expected error disappears — it is the one that works as a test.
- **Putting the directive on the wrong line.** `@ts-expect-error` applies to the single line immediately below it. A blank line or a comment in between moves it off the target, and the directive reports as unused. Keep it directly above the line it guards.
- **Writing the illegal call so it has a different error than intended.** A typo can make a line fail for an unrelated reason, so the directive passes while testing nothing. Keep each illegal line minimal — a single clearly-illegal transition — and add a legal call nearby to confirm the legal case still compiles.
- **Forgetting to run the type-check at all.** `vitest run` passing feels like done, but it leaves the type-level invariant unchecked. The machine is only fully tested when `tsc --noEmit` is green too.
```

## Practice

```task
id: tm-lamp-both
title: Test a lamp with runtime and type-level tests
goal: |
  Work in `~/lab/state-machine/app-lamp`. Build and test a two-state lamp with
  both kinds of test.

  - `tsconfig.json` with `strict`, `module: "nodenext"`, `target: "esnext"`,
    `allowImportingTsExtensions: true`, and `noEmit: true`.
  - `lamp.ts` exporting a `Graph` type and value where `off` accepts
    `toggle` -> `"on"` and `on` accepts `toggle` -> `"off"`, plus a generic
    `go<S extends keyof Graph, E extends keyof Graph[S]>(state, event): Graph[S][E]`.
  - `lamp.test.ts` — a Vitest file with two tests: `go("off", "toggle")` is
    `"on"`, and `go("on", "toggle")` is `"off"`.
  - `illegal.ts` — import `go`, then put `// @ts-expect-error` above a line
    `go("off", "flip")` (there is no `flip` event), asserting it does not
    compile.
setup: |
  mkdir -p /home/learner/lab/state-machine/app-lamp
hints:
  - 'The `Graph` is `{ off: { toggle: "on" }; on: { toggle: "off" } }`, with a matching value annotated `: Graph`.'
  - 'A Vitest test reads `expect(go("off", "toggle")).toBe("on")`.'
  - 'With a tsconfig present, run the type-level test as a bare `tsc --noEmit`, which checks every file including `illegal.ts`.'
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
