---
id: the-transition-function
title: "The transition function"
summary: "With the states and events named as types, the behavior of the machine is one function. `transition(state, event)` returns the next state. This lesson writes it so that the compiler checks that it is complete, with a `switch` over the states whose `default` branch assigns the narrowed value to `never`. On the day that you add a state and forget to handle it, the build fails and names the state that you missed. The lesson drives the document-review machine through a real sequence, watches the check catch a deliberate gap and shows how much less the compiler says without it."
minutes: 24
objectives:
  - "Write `transition(state, event)` as a `switch` over the union of states"
  - "Return the next state for each legal event, and the same state for any other event"
  - "Add a `never` default branch that makes the `switch` provably exhaustive"
  - "Drive the machine through a sequence of events and observe each step"
  - "Watch the `never` check fail and name the state that you forgot to handle"
sources:
  - title: "TypeScript Handbook: Narrowing (exhaustiveness checking with never)"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#exhaustiveness-checking
  - title: "TypeScript Handbook: The never type"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html#never
  - title: "Stately: Transitions and events"
    url: https://stately.ai/docs/transitions
resources:
  - title: "TypeScript Handbook: Narrowing (the switch statement)"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html
    kind: reference
    note: "How each case of a `switch` narrows the value, which is what lets the `never` check see the type that is left over in `default`."
  - title: "Wikipedia: Finite-state machine (the transition function)"
    url: https://en.wikipedia.org/wiki/Finite-state_machine#Mathematical_model
    kind: reference
    note: "The classic definition. A machine is a set of states, a set of inputs and a function from a state and an input to the next state, which is exactly what `transition` is."
---

## Behavior is a function

The states and events are the nouns. The behavior of the machine is a single verb. Given the state that you are in and an event that arrives, what state are you in next? That is one pure function, `transition(state, event)`, which returns a state. It holds all the rules for which event moves which state where in one place, with no hidden fields that change.

The two types from the last lesson drive it. This lesson writes `types.ts` again, so that it stands on its own, and adds the function in `transition.ts`.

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

$ tsc --noEmit transition.ts
```

These commands print nothing. The silence of `tsc` means that `transition.ts` and the `types.ts` that it imports have no errors.

The shape is a `switch` over the state, and inside each case a check on the event decides the next state.

- A document in `draft` moves to `inReview` on `submit`, and any other event leaves it where it is.
- In `inReview`, `approve` moves it to `approved`, and `reject` moves it to `rejected`.
- `approved` moves to `published` on `publish`, and `rejected` goes back to `draft` on `revise`.
- `published` is terminal. Every event leaves it `published`.

Returning `state` unchanged for an event that a state does not care about is a deliberate choice, and the next lesson revisits it. For now it means that the function is total, because it always returns some state.

Each `case` narrows `state` to one literal, and inside it a test of `event.type` narrows the event. So `event.by` would be available only inside the `approve` branch, as [[narrowing]] describes.

## Driving the machine

A transition function is easy to exercise. Start in a state, feed a list of events through it one at a time and watch the state change. `drive.ts` does that with three events.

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

$ tsx drive.ts
draft --submit--> inReview
inReview --approve--> approved
approved --publish--> published
final: published
```

Three events walk the document from `draft` to `published`. Each of the first three lines shows the state before, the event and the state after, and the last line is the state where the loop ended. `transition` is pure. It reads its two arguments and returns a value, and it touches nothing else. So the driver owns the current state in one `let`, and the function never has to.

## The `default` branch is the point

The interesting part of `transition` is the branch that should never run. After the five cases, control reaches `default` only when `state` is a value that none of them matched. The five cases cover the whole union, so by then the compiler has narrowed `state` to `never`, and assigning it to `const _exhaustive: never` is fine today. Its job is to break on the day that the union grows and this `switch` does not keep up.

`gap.ts` is a smaller machine with a fourth state, `archived`, and no case for it. The leftover flows into `default`, where it no longer fits `never`.

```console runnable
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

TS2322 names the state that you forgot, `"archived"`. Line 13, column 13 is `_exhaustive` in the `default` branch. With no `case "archived"`, once `draft`, `inReview` and `approved` are ruled out, `state` in `default` is still `"archived"`, which is not assignable to `never`. [[the-top-and-bottom]] explains why `never` is the one type that makes this work. Nothing except `never` is assignable to `never`, so any leftover value is rejected.

## Without the default

Delete the `default` branch, and the compiler still notices something, but it says much less. `nodefault.ts` is `gap.ts` without the branch, and its last line asks for the next state of an archived document.

```console runnable
$ cat > nodefault.ts <<'EOF'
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
  }
}
console.log(transition("archived", { type: "submit" }))
EOF

$ tsc --noEmit nodefault.ts
nodefault.ts(4,64): error TS2366: Function lacks ending return statement and return type does not include 'undefined'.

$ tsx nodefault.ts
undefined
```

TS2366 points at line 4, column 64, the return type `MachineState` in the signature. Every case returns, but no case covers `archived`, so control can fall out of the bottom of the `switch`, and the declared return type does not allow that. The error says that such a path exists, not which state takes it. `tsx` strips the types without checking them, so it runs the file anyway, and the archived document gets `undefined` as its next state.

TS2366 is also easy to lose. It needs a declared return type and a `switch` in which every case returns. Leave off the return type, and the same function compiles with no error. Write cases that assign to a variable instead of returning, and nothing reports the gap either. The `never` default works in every one of those shapes, and it names the state.

```quiz
id: tf-why-never
question: "Why assign the narrowed value to `const _exhaustive: never` in the `default` branch, instead of leaving `default` out?"
options:
  - text: "A missing case becomes a compile error that names the state, because an unhandled state reaches `default` and is not assignable to `never`, while a complete `switch` leaves `never` there and compiles"
    correct: true
  - "`default` is required in a TypeScript `switch`, because the syntax rejects a `switch` without one"
  - "It makes the `switch` run faster, because the compiler drops the unused branch"
  - "It silences the unhandled case at runtime, because `never` swallows the value"
explain: "The `never` assignment is a check at compile time. A complete `switch` leaves `never` in `default`, which assigns fine. An incomplete one leaves a real state there, which is not assignable to `never`, so the build fails and names the state. Without the branch, the best that you get is TS2366, which says that a path is missing but not which one."
```

```quiz
id: tf-return-state
question: "In `case \"published\": return state`, what does returning `state` unchanged express?"
options:
  - text: "`published` is a terminal state, because no event moves it, so every event leaves the document published"
    correct: true
  - "The function failed to handle the event and gives up, because `return state` is the path for errors"
  - "`published` is about to leave the union, because unused states return themselves"
  - "It is a placeholder to fill in later, because the compiler requires a `return` in every case"
explain: "Returning the current state for an event that a state does not act on means that the machine stays put. For `published`, that is every event, so it is terminal. The next lesson tightens this, so that an event that a state cannot handle is a type error instead of a silent no-op."
```

## Mistakes

```mistakes
- **Omitting the `never` default.** Without it, a forgotten state shows up at best as TS2366, which does not name the state, and with no declared return type it shows up nowhere. At runtime `transition` returns `undefined`. Add the `default` that assigns the narrowed state to `never`, so that the gap is a compile error that names the state.
- **Switching on the event instead of the state.** A `switch (event.type)` scatters the rules of each state across every event. Switch on the state first, because the state is what the machine is, and decide on the event inside each case.
- **Letting `transition` change anything outside itself.** Keep it pure. It takes a state and an event, and it returns the next state. The caller owns the current state, and a pure function is easy to test and to drive.
- **Annotating the leftover with a wider type, like `const _x: string = state`.** Only `never` catches a missing case. `string` or `MachineState` accepts the leftover and defeats the check, so the annotation in `default` must be `never`.
- **Throwing in `default` instead of the `never` check.** A `throw` turns a missing case into a crash at runtime. The `never` assignment turns it into a compile error that you fix before shipping, so prefer the compile error.
```

## Practice

```task
id: tf-turnstile
title: An exhaustive transition for a turnstile
goal: |
  Work in `~/lab/state-machine/task-turnstile`. A turnstile has two states
  and two events. Write `turnstile.ts` with these parts.

  - `type Gate = "locked" | "unlocked"` and
    `type GateEvent = { type: "coin" } | { type: "push" }`.
  - `function next(state: Gate, event: GateEvent): Gate`, written as a
    `switch` over `state`. In `locked`, a `coin` goes to `unlocked`, and any
    other event stays `locked`. In `unlocked`, a `push` goes to `locked`,
    and any other event stays `unlocked`. Add a `default` branch that
    assigns `state` to `const _exhaustive: never` and returns it.

  Then drive it from `"locked"` through the events `coin`, `push`, `push`
  and `coin`, and after each step print the type of the event, `->` and the
  new state.

  The first check runs `tsx turnstile.ts` and expects `coin -> unlocked`,
  `push -> locked`, `push -> locked` and `coin -> unlocked` on four lines.
  The second runs `tsc --noEmit turnstile.ts` and prints `clean` when the
  output has no `error TS` line. The third checks that `turnstile.ts`
  contains the word `never`.
setup: |
  mkdir -p /home/learner/lab/state-machine/task-turnstile
hints:
  - 'Switch on `state` first, and inside each case check `event.type`.'
  - 'The `default` branch declares `const _exhaustive: never = state` and then returns `_exhaustive`. It runs only when a state has no case.'
  - 'Pushing a locked turnstile leaves it locked, so the second `push` in a row stays `locked`.'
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
