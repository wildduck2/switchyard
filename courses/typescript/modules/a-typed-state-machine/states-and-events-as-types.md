---
id: states-and-events-as-types
title: "States and events as types"
summary: "A state machine has two vocabularies, the states that it can be in and the events that move it. The whole module stands on modeling both as types that the compiler understands. The states become a union of string literals, and the events become a discriminated union in which each event carries exactly its own payload. This lesson writes the types of the document-review machine, shows why a literal union beats a loose `string` and an `enum` here, and captures the compiler catching a mistyped state and a payload read from the wrong event."
minutes: 24
objectives:
  - "Model the set of states as a union of string literal types"
  - "Model events as a discriminated union keyed by a `type` field"
  - "Give each event its own typed payload, and read it only after narrowing"
  - "Explain why literal unions beat a bare `string` and an `enum` for this job"
  - "Recognize the errors that a mistyped state and a field read from the wrong event produce"
sources:
  - title: "TypeScript Handbook: Everyday Types (union types)"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#union-types
  - title: "TypeScript Handbook: Narrowing (discriminated unions)"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#discriminated-unions
  - title: "Stately: State machines and statecharts"
    url: https://stately.ai/docs/state-machines-and-statecharts
resources:
  - title: "TypeScript Handbook: Literal Types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#literal-types
    kind: reference
    note: "How a value like \"draft\" becomes a type of its own, which is the raw material of a union of states."
  - title: "Node.js: Running TypeScript natively (type stripping)"
    url: https://nodejs.org/api/typescript.html#type-stripping
    kind: reference
    note: "Why `node file.ts` runs a file that holds only types but refuses an `enum`. Node removes the types and runs what is left, and an `enum` is more than a type."
---

## Two vocabularies

A *state machine* describes something that is always in exactly one of a fixed set of states, and that moves between them only in response to a fixed set of events. A traffic light is red, green or yellow. It is never two of them at once, and there is no fourth color. A document in a review tool is a draft, in review, approved, rejected or published. The machine is the set of rules for which event moves which state where.

This module builds one such machine, a workflow for reviewing documents, and makes the type system enforce its rules. A transition that the workflow does not allow then fails to compile, instead of failing at runtime in front of a user. Everything starts from naming the two vocabularies as types, the states and the events.

## States as a union of literals

The states are a closed set of names. The tool for one of a fixed set of strings is a union of string literal types. Each state is its own literal type, and `|` joins them. `types.ts` holds the states and, below them, the events that the next section explains.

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

These commands print nothing.

`MachineState` is not `string`. It is these five strings and nothing else. A value typed `MachineState` must be one of the five, which is exactly the guarantee that a state machine needs, because there is no sixth state to forget. On its own, `"draft"` is a type with a single value, and the union collects the five of them into one type. [[unions-and-literals]] covers how literal types combine into a union like this one.

## Events as a discriminated union

Events are more than names. An approval carries who approved, and a rejection carries why. So the events are a discriminated union. Each member is an object with a shared literal field, here `type`, that says which event it is, plus whatever data that event carries. The `approve` member has `by: string`, and the `revise` member carries nothing but its tag.

The shared `type` field is the *discriminant*. Testing it tells the compiler exactly which member you hold, so you can read `by` only once you have checked that the event is an `approve`. [[narrowing]] is the mechanism that makes this safe.

`intro.ts` puts the two types to work. It builds a state and an event, and its function `label` reads the payload of each event after narrowing on `type`. `tsx` runs a TypeScript file directly.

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

$ tsx intro.ts
draft
approved by ada
submit
```

Each line comes from one `console.log`.

- `draft` is the state `start`.
- `approved by ada` is `label(ev)`. Inside `if (e.type === "approve")`, TypeScript has narrowed `e` to the member `{ type: "approve"; by: string }`, so `e.by` is available and typed `string`.
- `submit` is `label({ type: "submit" })`. By the last `return e.type`, the two members with a payload are ruled out. Only the events that carry nothing but a tag remain, and `e.type` is all that there is to return.

The payload is reachable in exactly the branch that has it, and nowhere else.

## The compiler holds the line

The point of spending types on this is the errors that you now get for free. A state that is not in the union is rejected, with a suggestion.

```console runnable
$ cat > typo.ts <<'EOF'
import type { MachineState } from "./types.ts"

const s: MachineState = "draftt"
console.log(s)
EOF

$ tsc --noEmit typo.ts
typo.ts(3,7): error TS2820: Type '"draftt"' is not assignable to type 'MachineState'. Did you mean '"draft"'?
```

TS2820 does more than reject `"draftt"`. The target is a small, known set of literals, so the compiler can see what you probably meant, and it says `Did you mean '"draft"'?`. Line 3, column 7 is the name `s`. A bare `string` type could never do that. It would accept the typo silently and let it fail later.

Reading a payload field without narrowing first is caught too.

```console runnable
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

The first line is the error. Line 4, column 12 is the `by` in `e.by`, and `by` is not on every member of the union, so it is out of reach until a check of `type` proves which member you hold. The indented second line names the first member that lacks it, the `submit` event. The discriminated union makes the link between an event and its data a fact that the compiler enforces.

## Why not an enum?

TypeScript has an `enum` feature, and a newcomer often reaches for it to name states. For a state machine a literal union is the better tool, and one concrete reason is how the code runs. Node 24 runs a `.ts` file by stripping the types out and running the JavaScript underneath. An `enum` is more than a type. It compiles to real code that exists at runtime, so Node refuses it.

```console runnable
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
file:///home/learner/lab/state-machine/enum.ts:1
  > enum State {
      Draft,
      InReview,
      Approved,
  > }

SyntaxError [ERR_UNSUPPORTED_TYPESCRIPT_SYNTAX]: TypeScript enum is not supported in strip-only mode
    at parseTypeScript (node:internal/modules/typescript:68:40)
    at processTypeScriptCode (node:internal/modules/typescript:146:42)
    at stripTypeScriptModuleTypes (node:internal/modules/typescript:215:22)
    at Module._compile (node:internal/modules/cjs/loader:1883:15)
    at Object..js (node:internal/modules/cjs/loader:2060:10)
    at Module.load (node:internal/modules/cjs/loader:1651:32)
    at Module._load (node:internal/modules/cjs/loader:1443:12)
    at wrapModuleLoad (node:internal/modules/cjs/loader:261:19)
    at Module.executeUserEntryPoint [as runMain] (node:internal/modules/run_main:154:5)
    at node:internal/main/run_main_module:33:47 {
  code: 'ERR_UNSUPPORTED_TYPESCRIPT_SYNTAX'
}

Node.js v24.22.2
```

Node never runs a line of the file. It reports the problem in four parts.

- The first line names the file and the line where the trouble starts, and the lines marked `>` show the `enum` that it cannot strip.
- The `SyntaxError` line is the reason. Node strips types only, which it calls strip-only mode, and an `enum` is not something it can strip.
- The `at` lines are the stack inside Node itself, ending in the step that strips the types. None of them point at your code.
- `code` is the error code to search for, and the last line names the version of Node.

A union of string literals has no such problem. It is purely a type, erased completely before the code runs, and its values are ordinary strings that you can log, compare and send over the network as they are. [[enums-and-const]] covers where enums still make sense and the `as const` object that usually replaces them. For a state machine, reach for the literal union.

```quiz
id: sem-why-discriminated
question: "Why model the events as a discriminated union such as `{ type: \"approve\"; by: string } | { type: \"reject\"; reason: string }` instead of one type `{ type: string; by?: string; reason?: string }`?"
options:
  - text: "The discriminated union ties each payload to its event, because `by` exists only on `approve`, while the flat shape makes every field optional on every event and lets you read `reason` off an `approve`"
    correct: true
  - "The flat shape does not compile in strict mode, because strict mode bans optional fields"
  - "A discriminated union runs faster, because the compiler turns it into a lookup table"
  - "`type` cannot be a field name, because it is a keyword"
explain: "In the flat shape, `by` and `reason` are optional on every event, so nothing links a payload to the event that carries it, and no narrowing is possible. The discriminated union gives each event exactly its own fields, and testing the `type` discriminant narrows to that member."
```

```quiz
id: sem-literal-vs-string
question: "What does typing a state as `MachineState`, the union of five literals, give you that typing it as `string` does not?"
options:
  - text: "Only the five named states are assignable, because the union is a closed set, so a typo like `\"draftt\"` is a compile error and the compiler can suggest the literal that you meant"
    correct: true
  - "Faster comparisons of strings, because literal types are compared at compile time"
  - "New states without editing the type, because a union grows on its own"
  - "Automatic conversion between states, because the union defines their order"
explain: "A literal union is a closed set. Assigning anything outside it is TS2820, often with a suggestion of the literal that you meant. `string` accepts every string, including typos and states that do not exist, so the mistake survives to runtime."
```

## Mistakes

```mistakes
- **Typing states as `string`.** It accepts every typo and every state that does not exist. Use a union of string literals, so that the set is closed and mistakes are compile errors.
- **Flattening the payloads into optional fields.** `{ type: string; by?: string; reason?: string }` lets you read `reason` off an `approve`. Give each event its own member, so that a payload belongs to exactly one event.
- **Reading a payload before narrowing.** `e.by` on a bare `MachineEvent` is TS2339, because `by` is not on every member. Check `e.type` first, and read the field inside that branch.
- **Reaching for an `enum`.** An enum emits code that runs, so `node file.ts` rejects it, and it buys nothing here that a literal union lacks. Use the union, and keep enums for the cases that [[enums-and-const]] describes.
- **Mixing up which tool needs the `.ts` extension.** `node file.ts` resolves a relative import only with its extension, so `"./transition"` fails with `ERR_MODULE_NOT_FOUND`. `tsx` resolves both spellings. `tsc` accepts `.ts` on an `import type`, but a value import that ends in `.ts` is TS5097 until a tsconfig turns on `allowImportingTsExtensions`. This module writes the extension, and its last lesson adds that tsconfig.
```

## Practice

```task
id: sem-model-signal
title: Model the states and events of a signal
goal: |
  Work in `~/lab/state-machine/task-signal`. Model a railway signal as two
  types in `signal.ts`.

  - `type Signal` is the union of the three literals `"red"`, `"green"` and
    `"yellow"`.
  - `type SignalEvent` is a discriminated union keyed by `type`, made of
    `{ type: "go" }`, `{ type: "caution"; seconds: number }` and
    `{ type: "stop" }`.

  Then write `function describe(e: SignalEvent): string`. It returns `"go"`
  for a go event, `"caution for " + e.seconds + "s"` for a caution event and
  `"stop"` for a stop event. Read `seconds` only after narrowing on `type`.

  Finish the file by logging three values in order, a
  `const start: Signal = "red"`, then `describe({ type: "go" })` and then
  `describe({ type: "caution", seconds: 3 })`.

  The first check runs `tsx signal.ts` and expects `red`, `go` and
  `caution for 3s` on three lines. The second runs `tsc --noEmit signal.ts`
  and prints `clean` when the output has no `error TS` line. The third
  checks that `signal.ts` contains the literals `"red"` and `"yellow"`.
setup: |
  mkdir -p /home/learner/lab/state-machine/task-signal
hints:
  - 'The states are `type Signal = "red" | "green" | "yellow"`.'
  - 'Each event member is `{ type: "..." }` plus its own fields, and `|` joins the members. Only the caution member has `seconds`.'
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
