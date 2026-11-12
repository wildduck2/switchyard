---
id: states-and-events-as-types
title: "States and events as types"
summary: "A state machine has two vocabularies — the states it can be in and the events that move it — and the whole module stands on modelling both as types the compiler understands: the states as a union of string literals, the events as a discriminated union where each event carries exactly its own payload. This lesson builds the document-review machine those types describe, shows why a literal union beats a loose `string` and why a discriminated union beats an `enum` here, and captures the compiler catching a mistyped state and a payload read from the wrong event."
minutes: 24
objectives:
  - "Model the set of states as a union of string literal types"
  - "Model events as a discriminated union keyed by a `type` field"
  - "Give each event its own typed payload and read it only after narrowing"
  - "Explain why literal unions beat a bare `string` and an `enum` for this job"
  - "Recognise the compiler errors a typo'd state and a wrong-arm field access produce"
sources:
  - title: "TypeScript Handbook: Everyday Types — union types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#union-types
  - title: "TypeScript Handbook: Narrowing — discriminated unions"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#discriminated-unions
  - title: "Stately: State machines and statecharts"
    url: https://stately.ai/docs/state-machines-and-statecharts
resources:
  - title: "TypeScript Handbook: Literal Types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#literal-types
    kind: reference
    note: "How a value like \"draft\" becomes a type of its own — the raw material of a state union."
  - title: "Node.js: Running TypeScript natively (type stripping)"
    url: https://nodejs.org/api/typescript.html#type-stripping
    kind: reference
    note: "Why `node file.ts` runs a file of types but refuses an enum — the strip-only mode that shapes what runnable code may use."
---

## Two vocabularies

A **state machine** is a precise way to describe something that is always in exactly one of a fixed set of *states*, and moves between them only in response to a fixed set of *events*. A traffic light is red, green, or yellow — never two at once, never a fourth. A document in a review tool is a draft, or in review, or approved, rejected, or published. The machine is the rules for which events move which states where.

The whole of this module builds one such machine — a document-review workflow — and makes the type system enforce its rules, so that a transition the workflow does not allow fails to *compile*, not at runtime in front of a user. Everything starts from naming the two vocabularies as types: the states, and the events.

## States as a union of literals

The states are a closed set of names. The exact tool for "one of this fixed set of strings" is a **union of string literal types** — each state is its own literal type, joined with `|`:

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
```

`MachineState` is not `string`. It is the five specific strings and nothing else. A value typed `MachineState` must be one of those five, which is exactly the guarantee a state machine needs: there is no sixth state to forget about. `[[unions-and-literals]]` covers how literal types combine into a union like this one; the short version is that `"draft"` on its own is a type inhabited by a single value, and the union is their sum.

## Events as a discriminated union

Events are more than names: an *approve* carries who approved, a *reject* carries why. So the events are a **discriminated union** — each arm is an object with a shared literal field, here `type`, that says which event it is, plus whatever data that event carries. The `approve` arm has a `by: string`; the `revise` arm carries nothing but its tag. That shared `type` field is the **discriminant**: testing it tells the compiler exactly which arm you hold, so you can reach for `by` only once you have checked you are on `approve`. `[[narrowing]]` is the mechanism that makes this safe.

Here is the machine's two types put to work — constructing a state and an event, and a function that reads each event's payload after narrowing on `type`:

```console runnable
$ cat > intro.ts <<'EOF'
import type { MachineState, MachineEvent } from "./types.ts"

const start: MachineState = "draft"
const ev: MachineEvent = { type: "approve", by: "ada" }

function label(e: MachineEvent): string {
  if (e.type === "approve") return "approved by " + e.by
  if (e.type === "reject") return "rejected: " + e.reason
  return e.type
}

console.log(start)
console.log(label(ev))
console.log(label({ type: "submit" }))
EOF
```

We run it with `tsx`, which executes a TypeScript file directly:

```console
$ tsx intro.ts
draft
approved by ada
submit
```

Inside `if (e.type === "approve")`, TypeScript has narrowed `e` to the `{ type: "approve"; by: string }` arm, so `e.by` is available and typed `string`. In the final `return e.type`, every arm with a payload has been ruled out, so the remaining events are the bare-tag ones and `e.type` is all there is to return. The payload is reachable in precisely the branch that has it, and nowhere else.

## The compiler holds the line

The point of spending types on this is the errors you now get for free. A state that is not in the union is rejected, with a suggestion:

```console
$ cat > typo.ts <<'EOF'
import type { MachineState } from "./types.ts"

const s: MachineState = "draftt"
console.log(s)
EOF

$ tsc --noEmit typo.ts
typo.ts(3,7): error TS2820: Type '"draftt"' is not assignable to type 'MachineState'. Did you mean '"draft"'?
```

**TS2820** does not just reject `"draftt"` — because the target is a small, known set of literals, the compiler can see what you probably meant and says `Did you mean '"draft"'?`. A bare `string` type could never do that; it would accept the typo silently and let it blow up later. And reading a payload field without first narrowing is caught too:

```console
$ cat > nofield.ts <<'EOF'
import type { MachineEvent } from "./types.ts"

function who(e: MachineEvent): string {
  return e.by
}
console.log(who({ type: "approve", by: "ada" }))
EOF

$ tsc --noEmit nofield.ts
nofield.ts(4,12): error TS2339: Property 'by' does not exist on type 'MachineEvent'.
  Property 'by' does not exist on type '{ type: "submit"; }'.
```

**TS2339**: `by` is not on *every* arm of the union — the `submit` arm has no `by` — so it is unreachable until you prove, by checking `type`, which arm you are in. The discriminated union makes "this event carries that data" a fact the compiler enforces.

## Why not an enum?

TypeScript has an `enum` feature, and a newcomer often reaches for it to name states. For a state machine, a literal union is the better tool, and one concrete reason is how the code runs. TypeScript 7 and Node can execute a `.ts` file by *stripping* the types out and running the JavaScript underneath — but an `enum` is not only types, it compiles to real runtime code, so the strip-only runner refuses it:

```console
$ cat > enum.ts <<'EOF'
enum State {
  Draft,
  InReview,
  Approved,
}

const s: State = State.Draft
console.log(s)
EOF

$ node enum.ts
SyntaxError [ERR_UNSUPPORTED_TYPESCRIPT_SYNTAX]: TypeScript enum is not supported in strip-only mode
```

A string-literal union has no such problem: it is purely a type, erased completely before the code runs, and its values are ordinary strings you can log, compare, and send over the wire as-is. `[[enums-and-const]]` covers where enums still make sense and the `as const` object that usually replaces them; for a state machine, reach for the literal union.

```quiz
id: sem-why-discriminated
question: "Why model the events as a discriminated union `{ type: \"approve\"; by: string } | { type: \"reject\"; reason: string } | ...` rather than one type `{ type: string; by?: string; reason?: string }`?"
options:
  - text: "The discriminated union ties each payload to its event, so `by` exists only on `approve`; the flat shape makes every field optional on every event, so the compiler cannot stop you reading `reason` off an `approve`"
    correct: true
  - "The flat shape does not compile in strict mode"
  - "A discriminated union runs faster at runtime"
  - "`type: string` is not allowed as a field name"
explain: "In the flat shape, `by` and `reason` are optional on all events, so nothing links a payload to the event that carries it and no narrowing is possible. The discriminated union gives each event exactly its own fields, and testing the `type` discriminant narrows to that arm."
```

```quiz
id: sem-literal-vs-string
question: "What does typing a state as `MachineState` (the five-literal union) give you that typing it as `string` does not?"
options:
  - text: "Only the five named states are assignable, so a typo like `\"draftt\"` is a compile error — and the compiler can even suggest the intended literal"
    correct: true
  - "Faster string comparisons at runtime"
  - "The ability to add new states without editing the type"
  - "Automatic conversion between states"
explain: "A literal union is a closed set: assigning anything outside it is TS2820, often with a \"did you mean\" fix-it. `string` accepts every string, including typos and states that do not exist, so the mistake survives to runtime."
```

## Mistakes

```mistakes
- **Typing states as `string`.** It accepts every typo and every nonexistent state. Use a union of string literals so the set is closed and mistakes are compile errors.
- **Flattening event payloads into optional fields.** `{ type: string; by?: string; reason?: string }` lets you read `reason` off an `approve`. Give each event its own arm so the payload belongs to exactly one event.
- **Reading a payload before narrowing.** `e.by` on a bare `MachineEvent` is TS2339, because `by` is not on every arm. Check `e.type` first, then read the field inside that branch.
- **Reaching for an `enum`.** An enum emits runtime code, so `node file.ts` strip mode rejects it, and it buys nothing a literal union lacks here. Use the union; keep `[[enums-and-const]]` for the cases that genuinely want one.
- **Forgetting the `.ts` in imports.** Under Node's resolution and this project's config, `import ... from \"./types\"` will not resolve — write `./types.ts`. The runnable project in this module imports with the extension throughout.
```

## Practice

```task
id: sem-model-signal
title: Model a signal's states and events
goal: |
  Work in `~/lab/state-machine/task-signal`. Model a railway signal as two
  types in `signal.ts`:

  - `type Signal` — the union of the three literals `"red"`, `"green"`, and
    `"yellow"`.
  - `type SignalEvent` — a discriminated union, keyed by `type`, of
    `{ type: "go" }`, `{ type: "caution"; seconds: number }`, and
    `{ type: "stop" }`.

  Then write `function describe(e: SignalEvent): string` that returns `"go"`
  for a go event, `"caution for " + e.seconds + "s"` for a caution event (you
  may read `seconds` only after narrowing on `type`), and `"stop"` for a stop
  event.

  Finish the file by logging, in order: a `const start: Signal = "red"`, then
  `describe({ type: "go" })`, then `describe({ type: "caution", seconds: 3 })`.
setup: |
  mkdir -p /home/learner/lab/state-machine/task-signal
hints:
  - 'The states are `type Signal = "red" | "green" | "yellow"`.'
  - 'Each event arm is `{ type: "..."; ...its own fields }`, joined with `|`. Only the caution arm has `seconds`.'
  - 'Narrow with `switch (e.type)` or `if (e.type === "caution")` before reading `e.seconds`.'
checks:
  - name: Running the file prints the start state and two event descriptions
    run: 'cd /home/learner/lab/state-machine/task-signal && tsx signal.ts'
    expect: |
      red
      go
      caution for 3s
  - name: It type-checks cleanly under strict
    run: 'cd /home/learner/lab/state-machine/task-signal && tsc --noEmit signal.ts 2>&1 | grep -qE "error TS" && echo errors || echo clean'
    expect: clean
  - name: The states are literals, not a bare string
    run: 'cd /home/learner/lab/state-machine/task-signal && grep -q ''"red"'' signal.ts && grep -q ''"yellow"'' signal.ts && echo ok'
    expect: ok
solution: |
  mkdir -p ~/lab/state-machine/task-signal
  cd ~/lab/state-machine/task-signal
  cat > signal.ts <<'EOF'
  type Signal = "red" | "green" | "yellow"

  type SignalEvent =
    | { type: "go" }
    | { type: "caution"; seconds: number }
    | { type: "stop" }

  function describe(e: SignalEvent): string {
    switch (e.type) {
      case "go":
        return "go"
      case "caution":
        return "caution for " + e.seconds + "s"
      case "stop":
        return "stop"
    }
  }

  const start: Signal = "red"
  console.log(start)
  console.log(describe({ type: "go" }))
  console.log(describe({ type: "caution", seconds: 3 }))
  EOF
  tsx signal.ts
```
