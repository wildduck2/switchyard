---
id: guards-and-actions
title: "Guards and actions"
summary: "A real workflow carries data as well as a state — a title, a revision count, who approved — and transitions depend on and change that data. This lesson adds a typed `Context` to the machine and two typed hooks on each transition: a `Guard`, a pure predicate `(ctx, event) => boolean` that must pass for the transition to fire, and an `Action`, a pure `(ctx, event) => Context` that computes the next context. The transition table becomes a mapped `Config` type keyed by state then event, and `send` reads the rule, checks the guard, runs the action, and returns the next machine. It captures a guard passing, a guard blocking an empty-title approval, and an action incrementing a revision count."
minutes: 28
objectives:
  - "Add a typed `Context` — the machine's extended state beyond the discrete state"
  - "Type a guard as `(ctx, event) => boolean` and an action as `(ctx, event) => Context`"
  - "Hang an optional guard and action on each transition rule"
  - "Build the transition table as a mapped `Config` type keyed by state then event type"
  - "Write `send` to look up the rule, run the guard, apply the action, and move"
  - "Read event payload inside an action only after narrowing on the event type"
sources:
  - title: "TypeScript Handbook: Mapped Types"
    url: https://www.typescriptlang.org/docs/handbook/2/mapped-types.html
  - title: "Stately: Guards"
    url: https://stately.ai/docs/guards
  - title: "Stately: Actions and actors"
    url: https://stately.ai/docs/actions
resources:
  - title: "TypeScript Handbook: More on Functions — function type expressions"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html#function-type-expressions
    kind: reference
    note: "The `(ctx: Context, event: MachineEvent) => boolean` syntax that names a guard's or action's shape as a reusable type."
  - title: "Stately: Context (extended state)"
    url: https://stately.ai/docs/context
    kind: reference
    note: "The statechart idea this lesson's Context implements — the quantitative data a machine carries alongside its one discrete state."
---

## A state is not all the machine knows

So far the machine is in exactly one of five states and nothing more. But a review workflow also knows things that are not states: the document's title, how many times it has been revised, who approved it. That data is the machine's **context** — its *extended state* — and it rides alongside the discrete state. Two documents can both be `inReview` yet differ entirely in context.

Context changes how transitions behave in two ways. A transition may be **conditional**: `approve` should fire only if the document actually has a title. And a transition may have an **effect**: approving should record *who* approved. TypeScript lets us name both as types — a guard for the condition, an action for the effect — and attach them to the rules in the table.

## Context, guards, and actions as types

Here is the machine with context added and the two hooks typed:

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

// state -> event type -> rule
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
```

It type-checks:

```console
$ tsc --noEmit machine.ts
```

Nothing printed — clean. Walk the new pieces:

- **`Context`** is the extended state: a title, a revision count, and `approvedBy`, which is `string | null` because nobody has approved yet at the start.
- **`Guard`** and **`Action`** are *function types*, named once with `[[functions-as-types]]` syntax so every rule can refer to them. A guard answers "may this transition fire?"; an action answers "what is the context afterwards?". Both take `(ctx, event)`.
- **`Rule`** bundles a `target` state with an optional `guard` and optional `action`. A plain transition is just `{ target }`.
- **`Config`** is a **mapped type**. `[S in MachineState]?` makes one optional entry per state; inside, `[E in MachineEvent["type"]]?` makes one optional entry per event *tag* (`MachineEvent["type"]` is the union `"submit" | "approve" | …`). So `Config` is "for each state, optionally, for each event, optionally, a rule" — the shape of a transition table. `[[mapped-types]]` is the full treatment.

## `send` runs the rule

`send` now takes the whole `Machine` (state plus context) and returns the next machine. Its four lines are the entire interpreter:

```text
const rule = config[machine.state]?.[event.type]   // 1. look up the rule
if (!rule) return machine                          // 2. no rule: stay put
if (rule.guard && !rule.guard(ctx, event)) return machine  // 3. guard blocks: stay put
const context = rule.action ? rule.action(ctx, event) : ctx // 4. action updates context
return { state: rule.target, context }             // ...and move
```

The `?.` matters: `config[machine.state]` may be `undefined` (a state with no outgoing transitions, like `published`), and `?.[event.type]` may be `undefined` (an event this state does not accept). Either way `rule` is `undefined` and the machine stays put — the lenient runtime behaviour, correct for events that arrive from outside. When a rule exists, the guard gates it and the action computes the new context before the state moves.

## Guards and actions at work

Three scenarios, in one driver, show all of it:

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
```

```console
$ tsx run-guards.ts
approved approvedBy: ada
inReview approvedBy: null
draft revisions: 3
```

Each line is a different hook firing:

- **Guard passes.** The document has the title `"Q4 report"`, so `ctx.title.trim().length > 0` is true, the `approve` transition fires, and its action records `approvedBy: "ada"`. The machine is `approved`.
- **Guard blocks.** The title is `"   "` — whitespace only — so `trim().length` is `0`, the guard returns `false`, and `send` returns the machine unchanged. It is still `inReview` and `approvedBy` is still `null`. No error, no exception: a blocked transition is simply a no-op, which is what a guard is for.
- **Action updates.** `revise` from `rejected` has no guard but an action that returns `{ ...ctx, revisions: ctx.revisions + 1 }`. Starting from `revisions: 2`, the machine lands in `draft` with `revisions: 3`.

Notice the `approve` action reads `event.by` only after `event.type === "approve"`. The action's parameter is the whole `MachineEvent` union, so `by` is not available until the type is narrowed — the same discipline from `[[narrowing]]`, now inside an action. The ternary returns the unchanged `ctx` on the (impossible-in-practice) other arms to keep the function total.

```quiz
id: ga-guard-blocks
question: "When a transition's guard returns `false`, what does `send` return?"
options:
  - text: "The machine unchanged — same state, same context — so a blocked transition is a no-op"
    correct: true
  - "A machine in an `error` state"
  - "`undefined`"
  - "It throws an exception the caller must catch"
explain: "`if (rule.guard && !rule.guard(ctx, event)) return machine` returns the current machine untouched. A guard gates a transition; failing it means the event is ignored, not that anything breaks."
```

```quiz
id: ga-action-pure
question: "Why does the `revise` action return `{ ...ctx, revisions: ctx.revisions + 1 }` instead of writing `ctx.revisions += 1`?"
options:
  - text: "An action is typed `(ctx, event) => Context` — it computes and returns a new context rather than mutating the old one, so `send` can build the next machine from its result and the previous machine is left intact"
    correct: true
  - "`+=` is not allowed on a number in strict mode"
  - "Returning a new object is required for the code to compile"
  - "Mutation would change the event, not the context"
explain: "Actions are pure: they take the current context and return the next one. `send` uses the returned value as the new machine's context. Mutating in place would make transitions depend on hidden shared state and break the one-way flow the machine relies on; the compiler allows mutation, so keeping actions pure is a discipline the types encourage by having actions return `Context`."
```

## Mistakes

```mistakes
- **Reading `event.by` in an action without narrowing.** The action receives the whole `MachineEvent` union, so `event.by` is TS2339 until you check `event.type === "approve"`. Narrow first, then read the payload.
- **Mutating the context in an action.** `ctx.revisions += 1` changes the caller's object. Return a fresh context — `{ ...ctx, revisions: ctx.revisions + 1 }` — so `send` owns the update and transitions stay pure.
- **Putting a precondition in the action instead of a guard.** If a transition should sometimes *not* fire, that belongs in a guard, which can block it. An action always runs once the transition is chosen; it cannot cancel the move.
- **Giving a guard side effects.** A guard is a predicate — it only answers yes or no. Logging, saving, or changing context inside a guard runs even when the guard is re-evaluated and makes the machine unpredictable. Keep effects in actions.
- **Forgetting the optional markers in `Config`.** Without the `?` on `[S in MachineState]?` and `[E in …]?`, every state would be required to list every event, and the table would not type-check. Most state/event pairs have no rule; the `?` makes them absent.
```

## Practice

```task
id: ga-ticket-reopens
title: A guarded, counting support ticket
goal: |
  Work in `~/lab/state-machine/task-ticket`. Model a support ticket in
  `ticket.ts`:

  - `type TicketState = "open" | "resolved"`,
    `type TicketEvent = { type: "resolve" } | { type: "reopen" }`,
    `type Context = { reopens: number }`, and
    `type Machine = { state: TicketState; context: Context }`.
  - `function send(m: Machine, event: TicketEvent): Machine`:
    from `open`, a `resolve` moves to `resolved` (context unchanged).
    From `resolved`, a `reopen` is **guarded** — it fires only while
    `m.context.reopens` is below `2` — and its **action** increments
    `reopens` by one as it moves back to `open`. Any other pairing returns
    `m` unchanged.

  Drive from `{ state: "open", context: { reopens: 0 } }` through the events
  `resolve, reopen, resolve, reopen, resolve, reopen`, printing
  `` `${event.type}: ${m.state} (reopens ${m.context.reopens})` `` after each.
setup: |
  mkdir -p /home/learner/lab/state-machine/task-ticket
hints:
  - 'Define a limit, e.g. `const MAX_REOPENS = 2`, and guard with `m.context.reopens >= MAX_REOPENS`.'
  - 'The reopen action returns a new context: `{ reopens: m.context.reopens + 1 }`.'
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
