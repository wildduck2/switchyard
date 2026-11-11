---
id: encoding-allowed-transitions
title: "Encoding allowed transitions"
summary: "The transition function of the previous lesson returns the state unchanged for an event a state cannot handle — a silent no-op. This lesson tightens that to a compile error by encoding the whole transition table as a type: a nested object type where each state maps the events it accepts to the state each one leads to, read by a generic `send<S, E>(state: S, event: E): Graph[S][E]` whose constraint `E extends keyof Graph[S]` means an event a state does not accept is rejected by `tsc`, and whose return type is the exact next state as a literal. It captures the three errors this buys — a wrong event, an event sent to a terminal state, and a mis-typed result — and is honest about the one case the typed table cannot cover."
minutes: 28
objectives:
  - "Encode the transition table as a nested object type keyed by state then event"
  - "Represent a terminal state as the empty object type, whose `keyof` is `never`"
  - "Write a generic `send<S, E>` constrained by `keyof Graph` and `keyof Graph[S]`"
  - "Return the exact next state as a literal via the indexed access `Graph[S][E]`"
  - "Read the three compiler errors illegal transitions now produce"
  - "Know when the typed table applies and when the runtime switch is the right tool"
sources:
  - title: "TypeScript Handbook: Keyof Type Operator"
    url: https://www.typescriptlang.org/docs/handbook/2/keyof-types.html
  - title: "TypeScript Handbook: Indexed Access Types"
    url: https://www.typescriptlang.org/docs/handbook/2/indexed-access-types.html
  - title: "TypeScript Handbook: Generics — generic constraints"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html#generic-constraints
resources:
  - title: "TypeScript Handbook: Everyday Types — the object type and `{}`"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#the-object-type
    kind: reference
    note: "Why `{}` as a state's entry has `keyof` of `never` — no keys — which is how a terminal state rejects every event."
  - title: "TypeScript Handbook: Generics — using type parameters in constraints"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html#using-type-parameters-in-generic-constraints
    kind: reference
    note: "The pattern `E extends keyof Graph[S]` — one type parameter constrained by another — which is exactly how the second argument is tied to the first."
---

## A no-op is not a guarantee

The `transition` function from the previous lesson is lenient by design: send a `draft` an event it does not handle and it returns `draft` unchanged. That is the right behaviour when events arrive at runtime from the outside world — a stray click should not crash the machine. But it means the *type system* says nothing about which events a state accepts. Writing `transition("draft", { type: "publish" })` compiles cleanly; you discover the mistake only by noticing the state did not move.

This lesson takes the opposite stance for the cases we can check at compile time. It encodes the transition table itself as a **type**, so that `send("draft", "publish")` is not a no-op but a *compile error*. The two approaches are complementary, and the last section says which to reach for; first, the table.

## The table as a type

A transition table is a mapping from a state, to an event, to the next state. That is exactly what a nested object type expresses — the outer keys are the states, and each state's value is an object whose keys are the events it accepts and whose values are the next states:

```console runnable
$ mkdir -p ~/lab/state-machine

$ cd ~/lab/state-machine

$ cat > encode.ts <<'EOF'
// For each state, the events it accepts and the state each leads to.
type Graph = {
  draft: { submit: "inReview" }
  inReview: { approve: "approved"; reject: "rejected" }
  approved: { publish: "published" }
  rejected: { revise: "draft" }
  published: {}
}

const graph: Graph = {
  draft: { submit: "inReview" },
  inReview: { approve: "approved", reject: "rejected" },
  approved: { publish: "published" },
  rejected: { revise: "draft" },
  published: {},
}

function send<S extends keyof Graph, E extends keyof Graph[S]>(
  state: S,
  event: E,
): Graph[S][E] {
  return graph[state][event]
}

const a = send("draft", "submit")
const b = send("inReview", "reject")
console.log(a)
console.log(b)
EOF
```

Two things live together here. `Graph` is a **type** — the rules, with no values. `graph` is a **value** of that type — the same table at runtime, which `send` indexes into to return the actual next state. The entry for `published` is `{}`, the empty object type: a terminal state that accepts no events. Running it confirms the values:

```console
$ tsx encode.ts
inReview
rejected
```

`send("draft", "submit")` returns `"inReview"` and `send("inReview", "reject")` returns `"rejected"` — the strings from the table. The interesting part is not the values but the *types* the compiler gave `a` and `b`, which the next sections draw out.

## The signature does the work

Every guarantee in this lesson comes from one signature, so it is worth reading slowly:

```text
function send<S extends keyof Graph, E extends keyof Graph[S]>(
  state: S,
  event: E,
): Graph[S][E]
```

- `S extends keyof Graph` — the first type parameter is constrained to the **keys of `Graph`**, which are the five state names. Pass a string that is not a state and `S` cannot be inferred. `[[keyof-and-indexed-access]]` covers `keyof`; here it produces `"draft" | "inReview" | "approved" | "rejected" | "published"`.
- `E extends keyof Graph[S]` — the second type parameter is constrained to the keys of *this state's* entry. `Graph[S]` is an **indexed access**: for `S = "draft"` it is `{ submit: "inReview" }`, whose `keyof` is `"submit"`. So the events you may pass are computed *per state*. This is the line that ties the event to the state.
- the return type `Graph[S][E]` — index twice: into the state, then into the event, landing on the exact next-state literal. For `send("draft", "submit")` that is `Graph["draft"]["submit"]`, which is `"inReview"` — not `string`, not `MachineState`, but the single literal `"inReview"`.

Because `S` and `E` are inferred from the arguments you pass, calling `send` with concrete string literals resolves the whole chain at compile time. `[[generic-constraints-and-defaults]]` is the mechanism that lets one type parameter's constraint mention another.

## Three errors you now get

The payoff is that three distinct mistakes become compile errors. Here they are in one file, each on its own line:

```console
$ cat > encode-bad.ts <<'EOF'
type Graph = {
  draft: { submit: "inReview" }
  inReview: { approve: "approved"; reject: "rejected" }
  approved: { publish: "published" }
  rejected: { revise: "draft" }
  published: {}
}
declare const graph: Graph
function send<S extends keyof Graph, E extends keyof Graph[S]>(
  state: S,
  event: E,
): Graph[S][E] {
  return graph[state][event]
}

// "publish" is not an event the draft state accepts.
send("draft", "publish")
// published accepts no events at all.
send("published", "submit")
// the result type is the exact next state, so a wrong annotation is caught.
const wrong: "draft" = send("inReview", "approve")
console.log(wrong)
EOF

$ tsc --noEmit encode-bad.ts
encode-bad.ts(17,15): error TS2345: Argument of type '"publish"' is not assignable to parameter of type '"submit"'.
encode-bad.ts(19,19): error TS2345: Argument of type '"submit"' is not assignable to parameter of type 'never'.
encode-bad.ts(21,7): error TS2322: Type '"approved"' is not assignable to type '"draft"'.
```

Read the three:

- **Wrong event.** `send("draft", "publish")` — with `S` inferred as `"draft"`, the parameter `E` is constrained to `keyof Graph["draft"]`, which is just `"submit"`. So `"publish"` is rejected: **TS2345**, `not assignable to parameter of type '"submit"'`. The compiler lists the only event `draft` accepts.
- **Terminal state.** `send("published", "submit")` — `Graph["published"]` is `{}`, and `keyof {}` is `never`. The parameter type is `never`, so *every* event is rejected: **TS2345**, `not assignable to parameter of type 'never'`. A state with no outgoing transitions accepts nothing, and the type says so. `[[the-top-and-bottom]]` explains why `never` is the type with no values and therefore no valid argument.
- **Wrong result.** `const wrong: "draft" = send("inReview", "approve")` — the call is legal and returns `"approved"`, but it is assigned to a variable annotated `"draft"`: **TS2322**, `'"approved"' is not assignable to type '"draft"'`. Because the return type is the precise literal, the compiler knows the next state statically and catches a wrong assumption about where a transition leads.

None of these needed a runtime check, a test, or a comment. The table is the single source of truth, and the signature turns every departure from it into a `tsc` error.

```quiz
id: eat-keyof-per-state
question: "In `send<S extends keyof Graph, E extends keyof Graph[S]>`, why is the second parameter constrained to `keyof Graph[S]` rather than a fixed union of all event names?"
options:
  - text: "`keyof Graph[S]` is computed from the specific state `S`, so the events you may pass are exactly the ones that state accepts; a fixed union would allow any event in any state"
    correct: true
  - "`keyof Graph[S]` runs faster than a union"
  - "A fixed union of event names is not legal TypeScript"
  - "It makes `S` optional"
explain: "`Graph[S]` is the entry for whichever state was inferred, and its `keyof` is that state's legal events. Constraining `E` to it ties the event to the state. A fixed union `\"submit\" | \"approve\" | ...` would accept `approve` in the `draft` state, which is the error we are trying to prevent."
```

```quiz
id: eat-empty-never
question: "Why does `send(\"published\", \"submit\")` fail with `not assignable to parameter of type 'never'`?"
options:
  - text: "`Graph[\"published\"]` is `{}`, and `keyof {}` is `never`, so the event parameter's type is `never` — no value is assignable to it, which is exactly how a terminal state rejects every event"
    correct: true
  - "`published` is misspelled in the table"
  - "`submit` is not a string literal"
  - "`never` means the compiler gave up"
explain: "The empty object type has no keys, so its `keyof` is `never`. A parameter typed `never` accepts no argument at all, which models a terminal state precisely: there is nothing you can send it."
```

## When the table is the wrong tool

The typed table rejects an illegal transition only when the state and event are **known literals at the call site**. That is perfect for a statically-written sequence — a setup script, a migration, a test. But events usually arrive at runtime, typed as the whole union:

```text
function handle(state: MachineState, event: MachineEvent) {
  // state is MachineState, event is MachineEvent — not literals.
  // send(state, event.type) cannot be checked per-state here:
  // E would have to be keyof Graph[MachineState], the INTERSECTION
  // of every state's events, which is never.
}
```

When the state is only known to be *some* `MachineState`, `keyof Graph[S]` collapses to the events common to *all* states — and since the states share no events, that is `never`. So the generic `send` is not the tool for a live event loop; the runtime `transition` switch from the previous lesson is, because it narrows on the actual state at runtime and handles whatever event arrives. Use the typed table where the transitions are fixed and known; use the runtime switch where they are dynamic. A real machine, as the testing lesson shows, often carries **both**: the switch to run, the table to prove illegal transitions in type-level tests.

## Mistakes

```mistakes
- **Expecting the table to check a runtime event.** `send(someState, someEvent.type)` where the arguments are union-typed does not get per-state checking — `keyof Graph[MachineState]` is `never`. The typed table is for literal call sites; use the runtime switch for dynamic events.
- **Writing a terminal state as `published: never` instead of `published: {}`.** `Graph["published"]` must be an object so the indexed access is well-formed; `{}` gives it `keyof` of `never`, which is what rejects events. `never` as the whole entry breaks `Graph[S]`.
- **Annotating `send`'s return as `MachineState`.** That throws away the precision — the whole point is that `Graph[S][E]` is the *exact* next literal, so a wrong assumption about the target is caught. Let the indexed access be the return type.
- **Letting `graph` (the value) drift from `Graph` (the type).** Annotate the constant `const graph: Graph = …` so that if you add a transition to the type but forget the value — or the reverse — `tsc` flags it. The type and the runtime table must agree.
- **Reaching for the table when a `switch` is clearer.** For a small machine driven by live events, the exhaustive `switch` reads better and handles the dynamic case. The typed table earns its keep when you want illegal transitions to be *compile* errors at known call sites.
```

## Practice

```task
id: eat-media-player
title: Encode a media player's transitions in a type
goal: |
  Work in `~/lab/state-machine/task-player`. A media player has three states —
  `idle`, `playing`, `paused` — and three events — `play`, `pause`, `stop`.
  In `player.ts`, encode the table as a type and read it with a generic:

  - `type Graph` with: `idle` accepts `play` -> `"playing"`; `playing` accepts
    `pause` -> `"paused"` and `stop` -> `"idle"`; `paused` accepts
    `play` -> `"playing"` and `stop` -> `"idle"`.
  - `const graph: Graph` — the same table as a value.
  - `function go<S extends keyof Graph, E extends keyof Graph[S]>(state: S, event: E): Graph[S][E]`
    returning `graph[state][event]`.

  Finish by logging `go("idle", "play")` then `go("playing", "stop")`.
setup: |
  mkdir -p /home/learner/lab/state-machine/task-player
hints:
  - 'Each state is a key of `Graph`; its value is an object of event -> next-state literals.'
  - 'The generic signature is `<S extends keyof Graph, E extends keyof Graph[S]>` returning `Graph[S][E]`.'
  - 'A state that accepts two events lists both, e.g. `playing: { pause: "paused"; stop: "idle" }`.'
checks:
  - name: Running prints the two transitions' next states
    run: 'cd /home/learner/lab/state-machine/task-player && tsx player.ts'
    expect: |
      playing
      idle
  - name: It type-checks cleanly under strict
    run: 'cd /home/learner/lab/state-machine/task-player && tsc --noEmit player.ts 2>&1 | grep -qE "error TS" && echo errors || echo clean'
    expect: clean
  - name: The transitions are encoded as a type read by a generic indexed access
    run: 'cd /home/learner/lab/state-machine/task-player && grep -q "keyof Graph\[S\]" player.ts && grep -q "Graph\[S\]\[E\]" player.ts && echo ok'
    expect: ok
solution: |
  mkdir -p ~/lab/state-machine/task-player
  cd ~/lab/state-machine/task-player
  cat > player.ts <<'EOF'
  type Graph = {
    idle: { play: "playing" }
    playing: { pause: "paused"; stop: "idle" }
    paused: { play: "playing"; stop: "idle" }
  }

  const graph: Graph = {
    idle: { play: "playing" },
    playing: { pause: "paused", stop: "idle" },
    paused: { play: "playing", stop: "idle" },
  }

  function go<S extends keyof Graph, E extends keyof Graph[S]>(
    state: S,
    event: E,
  ): Graph[S][E] {
    return graph[state][event]
  }

  console.log(go("idle", "play"))
  console.log(go("playing", "stop"))
  EOF
  tsx player.ts
```
