---
id: the-transition-function
title: "The transition function"
summary: "With states and events named as types, the machine's behaviour is one function — `transition(state, event)` returns the next state — and the job of this lesson is to write it so the compiler checks it is complete: a `switch` over the states whose `default` branch assigns the narrowed value to `never`, so the day you add a state and forget to handle it, the build fails and names the state you missed. It drives the document-review machine through a real sequence and watches the exhaustiveness check catch a deliberate gap."
minutes: 24
objectives:
  - "Write `transition(state, event)` as a `switch` over the state union"
  - "Return the next state for each legal event and leave illegal ones unchanged"
  - "Add a `never` default branch that makes the switch provably exhaustive"
  - "Drive the machine through a sequence of events and observe each step"
  - "Watch the `never` check fail and name a state you forgot to handle"
sources:
  - title: "TypeScript Handbook: Narrowing — exhaustiveness checking with never"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#exhaustiveness-checking
  - title: "TypeScript Handbook: The never type"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html#never
  - title: "Stately: Transitions and events"
    url: https://stately.ai/docs/transitions
resources:
  - title: "TypeScript Handbook: Narrowing — the switch statement"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html
    kind: reference
    note: "How each case of a switch narrows the value, which is what lets the never check see the leftover type in default."
  - title: "Wikipedia: Finite-state machine — the transition function"
    url: https://en.wikipedia.org/wiki/Finite-state_machine#Mathematical_model
    kind: reference
    note: "The classic definition: a machine is a set of states, a set of inputs, and a function from (state, input) to a next state — exactly what transition is."
---

## Behaviour is a function

The states and events are the nouns; the machine's behaviour is a single verb: given the state you are in and an event that arrives, what state are you in next? That is one pure function, `transition(state, event) => state`. It holds all the rules — which events move which states where — in one place, with no hidden mutable fields. The same two types from the previous lesson drive it, so we recreate them and add the function:

```console runnable
$ mkdir -p ~/lab/state-machine

$ cd ~/lab/state-machine

$ cat > types.ts <<'EOF'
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
EOF

$ cat > transition.ts <<'EOF'
import type { MachineState, MachineEvent } from "./types.ts"

export function transition(
  state: MachineState,
  event: MachineEvent,
): MachineState {
  switch (state) {
    case "draft":
      return event.type === "submit" ? "inReview" : state
    case "inReview":
      if (event.type === "approve") return "approved"
      if (event.type === "reject") return "rejected"
      return state
    case "approved":
      return event.type === "publish" ? "published" : state
    case "rejected":
      return event.type === "revise" ? "draft" : state
    case "published":
      return state
    default: {
      const _exhaustive: never = state
      return _exhaustive
    }
  }
}
EOF
```

The shape is a `switch` over the **state**, and within each case, a check on the **event** that decides the next state. The rule for a document in `draft` is "`submit` moves you to `inReview`; any other event leaves you where you are." A `published` document is terminal — every event leaves it `published`. Returning `state` unchanged for an event a state does not care about is a deliberate choice we will revisit in the next lesson; for now it means the function is total — it always returns *some* state.

The function type-checks cleanly:

```console
$ tsc --noEmit transition.ts
```

`tsc` printed nothing, so there are no errors. Each `case` narrows `state` to one literal, and inside it `event.type` narrows the event — reading `e.by` would be available only inside the `approve` branch, just as `[[narrowing]]` describes.

## Driving the machine

A transition function is easy to exercise: start in a state, fold a list of events through it, and watch the state change. We run the driver with `tsx`:

```console runnable
$ cat > drive.ts <<'EOF'
import type { MachineEvent, MachineState } from "./types.ts"
import { transition } from "./transition.ts"

const events: MachineEvent[] = [
  { type: "submit" },
  { type: "approve", by: "ada" },
  { type: "publish" },
]

let state: MachineState = "draft"
for (const event of events) {
  const next = transition(state, event)
  console.log(`${state} --${event.type}--> ${next}`)
  state = next
}
console.log("final:", state)
EOF
```

```console
$ tsx drive.ts
draft --submit--> inReview
inReview --approve--> approved
approved --publish--> published
final: published
```

Three events walk the document from `draft` to `published`, and each line shows the state before, the event, and the state after. Because `transition` is pure — it reads its two arguments and returns a value, touching nothing else — the driver owns the "current state" in one `let` and the function never has to.

## The `default` branch is the point

The interesting part of `transition` is the branch that should never run. After the five `case`s, control reaches `default` only if `state` is some value none of them matched — and since the five cases cover the whole union, the compiler has narrowed `state` to `never` by the time it gets there. Assigning it to `const _exhaustive: never` is therefore fine *today*. Its job is to break the day the union grows and this switch does not keep up.

Add a sixth state but forget to handle it, and the leftover flows into `default` where it no longer fits `never`:

```console
$ cat > gap.ts <<'EOF'
type MachineState = "draft" | "inReview" | "approved" | "archived"
type MachineEvent = { type: "submit" } | { type: "approve" }

function transition(state: MachineState, event: MachineEvent): MachineState {
  switch (state) {
    case "draft":
      return event.type === "submit" ? "inReview" : state
    case "inReview":
      return event.type === "approve" ? "approved" : state
    case "approved":
      return state
    default: {
      const _exhaustive: never = state
      return _exhaustive
    }
  }
}
console.log(transition("draft", { type: "submit" }))
EOF

$ tsc --noEmit gap.ts
gap.ts(13,13): error TS2322: Type '"archived"' is not assignable to type 'never'.
```

**TS2322**, and the message *names the state you forgot*: `"archived"`. There is no `case "archived"`, so after `draft`, `inReview`, and `approved` are ruled out, `state` in `default` is still `"archived"`, which is not assignable to `never`. Without this branch, the missing case would be a silent bug — `transition` would fall out of the `switch` and return `undefined` for an archived document. With it, the gap is a compile error that points at the exact line. `[[the-top-and-bottom]]` explains why `never` is the one type that makes this work: nothing except `never` is assignable to `never`, so any leftover value is rejected.

```quiz
id: tf-why-never
question: "Why assign the narrowed value to `const _exhaustive: never` in the `default` branch instead of just omitting `default`?"
options:
  - text: "If every state is handled, `state` is narrowed to `never` in `default`, so the assignment compiles; if a state is unhandled, that state reaches `default` and fails to assign to `never` — turning a missing case into a compile error"
    correct: true
  - "`default` is required syntactically in a TypeScript switch"
  - "It makes the switch run faster"
  - "`never` silences the unhandled case at runtime"
explain: "The never assignment is a compile-time exhaustiveness check. An exhaustive switch leaves `never` in default, which assigns fine. A non-exhaustive switch leaves a real state there, which will not assign to `never`, so the build fails and names the state."
```

```quiz
id: tf-return-state
question: "In `case \"published\": return state`, what does returning `state` unchanged express?"
options:
  - text: "`published` is a terminal state — no event moves it, so every event leaves the document published"
    correct: true
  - "The function failed to handle the event and gives up"
  - "`published` will be removed from the union"
  - "It is a placeholder that must be filled in later"
explain: "Returning the current state for an event a state does not act on means the machine stays put. For `published`, that is every event — it is terminal. The next lesson tightens this so that an event a state cannot handle is a type error rather than a silent no-op."
```

## Mistakes

```mistakes
- **Omitting the `never` default.** Without it, a forgotten state makes `transition` return `undefined` silently. Add the `default` that assigns the narrowed state to `never`, so the gap is a compile error.
- **Switching on the event instead of the state.** A `switch (event.type)` scatters each state's rules across every event. Switch on the **state** first — that is the thing the machine *is* — then decide per event inside.
- **Letting `transition` mutate external state.** Keep it pure: it takes `(state, event)` and returns the next state. The caller owns the current state. A pure transition is trivial to test and to drive.
- **Using a non-literal in the assignment, like `const _x: string = state`.** Only `never` catches a missing case; `string` or `MachineState` would accept the leftover and defeat the check. The default's annotation must be `never`.
- **Throwing in `default` instead of the `never` check.** A `throw` turns a missing case into a *runtime* crash; the `never` assignment turns it into a *compile* error you fix before shipping. Prefer the compile error.
```

## Practice

```task
id: tf-turnstile
title: An exhaustive transition for a turnstile
goal: |
  Work in `~/lab/state-machine/task-turnstile`. A turnstile has two states and
  two events. In `turnstile.ts`:

  - `type Gate = "locked" | "unlocked"` and
    `type GateEvent = { type: "coin" } | { type: "push" }`.
  - `function next(state: Gate, event: GateEvent): Gate` as a `switch` over
    `state`: in `locked`, a `coin` goes to `unlocked` (any other event stays
    `locked`); in `unlocked`, a `push` goes to `locked` (any other event stays
    `unlocked`). Add a `default` branch that assigns `state` to
    `const _exhaustive: never` and returns it.

  Then drive it from `"locked"` through the events
  `coin`, `push`, `push`, `coin`, printing `` `${event.type} -> ${state}` ``
  after each step.
setup: |
  mkdir -p /home/learner/lab/state-machine/task-turnstile
hints:
  - 'Switch on `state` first; inside each case, check `event.type`.'
  - 'The `default` branch is `const _exhaustive: never = state; return _exhaustive` — reached only if a state is unhandled.'
  - 'Pushing a locked turnstile leaves it locked, so the second `push` after a `push` stays `locked`.'
checks:
  - name: Driving the four events prints the right transitions
    run: 'cd /home/learner/lab/state-machine/task-turnstile && tsx turnstile.ts'
    expect: |
      coin -> unlocked
      push -> locked
      push -> locked
      coin -> unlocked
  - name: It type-checks cleanly under strict
    run: 'cd /home/learner/lab/state-machine/task-turnstile && tsc --noEmit turnstile.ts 2>&1 | grep -qE "error TS" && echo errors || echo clean'
    expect: clean
  - name: The switch has a never exhaustiveness guard
    run: 'cd /home/learner/lab/state-machine/task-turnstile && grep -q "never" turnstile.ts && echo ok'
    expect: ok
solution: |
  mkdir -p ~/lab/state-machine/task-turnstile
  cd ~/lab/state-machine/task-turnstile
  cat > turnstile.ts <<'EOF'
  type Gate = "locked" | "unlocked"
  type GateEvent = { type: "coin" } | { type: "push" }

  function next(state: Gate, event: GateEvent): Gate {
    switch (state) {
      case "locked":
        return event.type === "coin" ? "unlocked" : "locked"
      case "unlocked":
        return event.type === "push" ? "locked" : "unlocked"
      default: {
        const _exhaustive: never = state
        return _exhaustive
      }
    }
  }

  const events: GateEvent[] = [
    { type: "coin" },
    { type: "push" },
    { type: "push" },
    { type: "coin" },
  ]
  let state: Gate = "locked"
  for (const event of events) {
    state = next(state, event)
    console.log(event.type, "->", state)
  }
  EOF
  tsx turnstile.ts
```
