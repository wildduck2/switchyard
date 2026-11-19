---
id: guards-and-actions
title: "Guards and actions"
summary: "A real workflow carries data as well as a state, such as a title, a count of revisions and who approved. Transitions depend on that data and change it. This lesson adds a typed `Context` to the machine and two typed hooks to each transition. A `Guard` is a pure predicate `(ctx, event) => boolean` that must pass for the transition to fire, and an `Action` is a pure `(ctx, event) => Context` that computes the next context. The transition table becomes a mapped `Config` type keyed by state and then by event, and `send` reads the rule, checks the guard, runs the action and returns the next machine. The lesson captures a guard passing, a guard blocking the approval of an empty title and an action adding to a count of revisions."
minutes: 28
objectives:
  - "Add a typed `Context`, the extended state that the machine carries beyond its state"
  - "Type a guard as `(ctx, event) => boolean` and an action as `(ctx, event) => Context`"
  - "Hang an optional guard and action on each transition rule"
  - "Build the transition table as a mapped `Config` type keyed by state and then by event type"
  - "Write `send` to look up the rule, run the guard, apply the action and move"
  - "Read the payload of an event inside an action only after narrowing on its type"
sources:
  - title: "TypeScript Handbook: Mapped Types"
    url: https://www.typescriptlang.org/docs/handbook/2/mapped-types.html
  - title: "Stately: Guards"
    url: https://stately.ai/docs/guards
  - title: "Stately: Actions and actors"
    url: https://stately.ai/docs/actions
resources:
  - title: "TypeScript Handbook: More on Functions (function type expressions)"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html#function-type-expressions
    kind: reference
    note: "The `(ctx: Context, event: MachineEvent) => boolean` syntax, which names the shape of a guard or an action as a reusable type."
  - title: "Stately: Context (extended state)"
    url: https://stately.ai/docs/context
    kind: reference
    note: "The statechart idea that the `Context` of this lesson implements, the data that a machine carries alongside its one state."
---

## A state is not all the machine knows

So far the machine is in exactly one of five states and knows nothing more. But a review workflow also knows things that are not states, such as the title of the document, how many times it has been revised and who approved it. That data is the *context* of the machine, also called its extended state, and it rides alongside the state. Two documents can both be `inReview` and still differ entirely in context.

Context changes how transitions behave in two ways. A transition may be conditional, because `approve` should fire only when the document actually has a title. And a transition may have an effect, because approving should record who approved. TypeScript can name both as types, a guard for the condition and an action for the effect, and the rules in the table can carry them.

## Context, guards and actions as types

`machine.ts` is the machine with context added and the two hooks typed. Its `send` function is the whole interpreter, and the next section reads it line by line.

```console runnable
$ mkdir -p ~/lab/state-machine

$ cd ~/lab/state-machine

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

export type Rule = {
  target: MachineState
  guard?: Guard
  action?: Action
}

// For each state, and for each event type, an optional rule.
export type Config = {
  [S in MachineState]?: {
    [E in MachineEvent["type"]]?: Rule
  }
}

export type Machine = { state: MachineState; context: Context }

export const config: Config = {
  draft: {
    submit: { target: "inReview" },
  },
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
  approved: {
    publish: { target: "published" },
  },
}

export function send(machine: Machine, event: MachineEvent): Machine {
  const rule = config[machine.state]?.[event.type]
  if (!rule) return machine
  if (rule.guard && !rule.guard(machine.context, event)) return machine
  const context = rule.action ? rule.action(machine.context, event) : machine.context
  return { state: rule.target, context }
}
EOF

$ tsc --noEmit machine.ts
```

These commands print nothing, so `machine.ts` has no errors. The new pieces are these.

- `Context` is the extended state, a title, a revision count and `approvedBy`. `approvedBy` is `string | null`, because nobody has approved the document at the start.
- `Guard` and `Action` are function types, named once in the syntax that [[functions-as-types]] covers, so that every rule can refer to them. A guard answers whether this transition may fire. An action answers what the context is afterwards. Both take the context and the event.
- `Rule` bundles a `target` state with an optional `guard` and an optional `action`. A plain transition is only `{ target }`.
- `Config` is a mapped type. `[S in MachineState]?` makes one optional entry for each state. Inside it, `[E in MachineEvent["type"]]?` makes one optional entry for each tag of an event, because `MachineEvent["type"]` is the union `"submit" | "approve" | "reject" | "revise" | "publish"`. So `Config` describes an optional rule for each event in each state, which is the shape of a transition table. [[mapped-types]] is the full treatment.
- `Machine` pairs the current state with the current context, and `config` is the table itself, typed as `Config`.

## `send` runs the rule

`send` now takes the whole `Machine`, the state plus the context, and returns the next machine. Its body is five lines.

```ts
const rule = config[machine.state]?.[event.type]
if (!rule) return machine
if (rule.guard && !rule.guard(machine.context, event)) return machine
const context = rule.action ? rule.action(machine.context, event) : machine.context
return { state: rule.target, context }
```

1. The first line looks up the rule for the current state and the type of the event.
2. With no rule, the machine stays where it is.
3. When a guard exists and returns `false`, the machine also stays where it is.
4. When an action exists, it computes the new context. Otherwise the context carries over unchanged.
5. The last line moves to the target state with that context.

The `?.` matters. `config[machine.state]` may be `undefined`, for a state such as `published` with no transitions out. `?.[event.type]` may be `undefined` too, for an event that this state does not accept. Either way `rule` is `undefined` and the machine stays put, which is the lenient behavior that suits events from outside. When a rule exists, the guard gates it, and the action computes the new context before the state moves.

## Guards and actions at work

`run-guards.ts` shows all of it in three scenarios.

```console runnable
$ cat > run-guards.ts <<'EOF'
import { send, type Machine } from "./machine.ts"

// A guard that passes: the title is non-empty.
let m: Machine = {
  state: "draft",
  context: { title: "Q4 report", revisions: 0, approvedBy: null },
}
m = send(m, { type: "submit" })
m = send(m, { type: "approve", by: "ada" })
console.log(m.state, "approvedBy:", m.context.approvedBy)

// A guard that blocks: an empty title cannot be approved.
let empty: Machine = {
  state: "inReview",
  context: { title: "   ", revisions: 0, approvedBy: null },
}
const after = send(empty, { type: "approve", by: "ada" })
console.log(after.state, "approvedBy:", after.context.approvedBy)

// An action that updates context: revise increments the revision count.
let rej: Machine = {
  state: "rejected",
  context: { title: "Q4 report", revisions: 2, approvedBy: null },
}
rej = send(rej, { type: "revise" })
console.log(rej.state, "revisions:", rej.context.revisions)
EOF

$ tsx run-guards.ts
approved approvedBy: ada
inReview approvedBy: null
draft revisions: 3
```

Each line shows a different hook at work.

- The guard passes. The document has the title `"Q4 report"`, so `ctx.title.trim().length > 0` is true, the `approve` transition fires, and its action records `approvedBy: "ada"`. The machine is `approved`.
- The guard blocks. The title `"   "` holds only spaces, so `trim().length` is `0`, the guard returns `false`, and `send` returns the machine unchanged. It is still `inReview`, and `approvedBy` is still `null`. There is no error and no exception. A blocked transition is a no-op, which is what a guard is for.
- The action updates. `revise` from `rejected` has no guard, but its action returns `{ ...ctx, revisions: ctx.revisions + 1 }`. Starting from `revisions: 2`, the machine lands in `draft` with `revisions: 3`.

The `approve` action reads `event.by` only after `event.type === "approve"`. The parameter of the action is the whole `MachineEvent` union, so `by` is out of reach until the type is narrowed, the same discipline as in [[narrowing]], now inside an action. The table runs this action only for `approve` events, so the other branch of the ternary never runs in practice. It returns the unchanged `ctx` to keep the function total.

```quiz
id: ga-guard-blocks
question: "When the guard of a transition returns `false`, what does `send` return?"
options:
  - text: "The machine unchanged, with the same state and the same context, because a blocked transition is a no-op"
    correct: true
  - "A machine in an `error` state, because a failed guard is an error"
  - "`undefined`, because the rule did not produce a machine"
  - "Nothing, because it throws an exception that the caller must catch"
explain: "`if (rule.guard && !rule.guard(machine.context, event)) return machine` returns the current machine untouched. A guard gates a transition. Failing it means that the event is ignored, not that anything breaks."
```

```quiz
id: ga-action-pure
question: "Why does the `revise` action return `{ ...ctx, revisions: ctx.revisions + 1 }` instead of writing `ctx.revisions += 1`?"
options:
  - text: "The action computes a new context instead of changing the old one, because it is typed `(ctx, event) => Context`, so `send` builds the next machine from its result and the previous machine stays intact"
    correct: true
  - "`+=` is not allowed on a number in strict mode, because strict mode forbids compound assignment"
  - "Only a new object compiles, because the compiler rejects an action that returns its argument"
  - "Mutation would change the event, because `ctx` and the event share one object"
explain: "Actions are pure. They take the current context and return the next one, and `send` uses the returned value as the context of the new machine. Changing the context in place would make transitions depend on hidden shared state. The compiler allows mutation, so keeping actions pure is a discipline, and the return type `Context` encourages it."
```

## Mistakes

```mistakes
- **Reading `event.by` in an action without narrowing.** The action receives the whole `MachineEvent` union, so `event.by` is TS2339 until you check `event.type === "approve"`. Narrow first, and then read the payload.
- **Changing the context in place inside an action.** `ctx.revisions += 1` changes the object that the caller holds. Return a fresh context, `{ ...ctx, revisions: ctx.revisions + 1 }`, so that `send` owns the update and transitions stay pure.
- **Putting a precondition in the action instead of a guard.** If a transition should sometimes not fire, that check belongs in a guard, which can block it. An action runs once the transition is chosen, and it cannot cancel the move.
- **Giving a guard side effects.** A guard runs on every attempt, before `send` knows whether the transition fires. A log line or a save inside it runs even when the guard blocks the move. Keep a guard to a yes or a no, and put effects in actions.
- **Forgetting the optional markers in `Config`.** Without the `?` on `[E in MachineEvent["type"]]`, every entry must list all five events, and each entry in `config` is TS2739 for the events that it lacks. Without the `?` on `[S in MachineState]`, `config` is TS2741, because it has no entry for `published`. Most pairs of a state and an event have no rule, and the `?` lets them be absent.
```

## Practice

```task
id: ga-ticket-reopens
title: A support ticket with a guard and a counter
goal: |
  Work in `~/lab/state-machine/task-ticket`. Model a support ticket in
  `ticket.ts`.

  - Write `type TicketState = "open" | "resolved"`,
    `type TicketEvent = { type: "resolve" } | { type: "reopen" }`,
    `type Context = { reopens: number }` and
    `type Machine = { state: TicketState; context: Context }`.
  - Write `function send(m: Machine, event: TicketEvent): Machine`. From
    `open`, a `resolve` moves to `resolved` and keeps the context. From
    `resolved`, a `reopen` has a guard. It fires only while
    `m.context.reopens` is below `2`, and its action adds one to `reopens`
    as it moves back to `open`. Any other pair of state and event returns
    `m` unchanged.

  Drive the machine from `{ state: "open", context: { reopens: 0 } }`
  through the events `resolve`, `reopen`, `resolve`, `reopen`, `resolve`
  and `reopen`, and after each one print
  `` `${event.type}: ${m.state} (reopens ${m.context.reopens})` ``.

  The first check runs `tsx ticket.ts` and expects these six lines.

      resolve: resolved (reopens 0)
      reopen: open (reopens 1)
      resolve: resolved (reopens 1)
      reopen: open (reopens 2)
      resolve: resolved (reopens 2)
      reopen: resolved (reopens 2)

  The last line is the guard blocking the third reopen. The second check
  runs `tsc --noEmit ticket.ts` and prints `clean` when the output has no
  `error TS` line. The third checks that `ticket.ts` contains the word
  `reopens`.
setup: |
  mkdir -p /home/learner/lab/state-machine/task-ticket
hints:
  - 'Define a limit such as `const MAX_REOPENS = 2`, and let the guard return `m` unchanged when `m.context.reopens >= MAX_REOPENS`.'
  - 'The reopen action returns a new context, `{ reopens: m.context.reopens + 1 }`.'
  - 'After two reopens the guard blocks the third, so the final `reopen` leaves the ticket `resolved`.'
checks:
  - name: Driving the events shows the guard capping reopens at two
    run: 'cd /home/learner/lab/state-machine/task-ticket && tsx ticket.ts'
    expect: |
      resolve: resolved (reopens 0)
      reopen: open (reopens 1)
      resolve: resolved (reopens 1)
      reopen: open (reopens 2)
      resolve: resolved (reopens 2)
      reopen: resolved (reopens 2)
  - name: It type-checks cleanly under strict
    run: 'cd /home/learner/lab/state-machine/task-ticket && tsc --noEmit ticket.ts 2>&1 | grep -qE "error TS" && echo errors || echo clean'
    expect: clean
  - name: The machine carries a reopen count in its context
    run: 'cd /home/learner/lab/state-machine/task-ticket && grep -q "reopens" ticket.ts && echo ok'
    expect: ok
solution: |
  mkdir -p ~/lab/state-machine/task-ticket
  cd ~/lab/state-machine/task-ticket
  cat > ticket.ts <<'EOF'
  type TicketState = "open" | "resolved"
  type TicketEvent = { type: "resolve" } | { type: "reopen" }
  type Context = { reopens: number }
  type Machine = { state: TicketState; context: Context }

  const MAX_REOPENS = 2

  function send(m: Machine, event: TicketEvent): Machine {
    if (m.state === "open" && event.type === "resolve") {
      return { state: "resolved", context: m.context }
    }
    if (m.state === "resolved" && event.type === "reopen") {
      // guard: no more than MAX_REOPENS
      if (m.context.reopens >= MAX_REOPENS) return m
      // action: count the reopen
      return { state: "open", context: { reopens: m.context.reopens + 1 } }
    }
    return m
  }

  let m: Machine = { state: "open", context: { reopens: 0 } }
  const events: TicketEvent[] = [
    { type: "resolve" },
    { type: "reopen" },
    { type: "resolve" },
    { type: "reopen" },
    { type: "resolve" },
    { type: "reopen" },
  ]
  for (const e of events) {
    m = send(m, e)
    console.log(`${e.type}: ${m.state} (reopens ${m.context.reopens})`)
  }
  EOF
  tsx ticket.ts
```
