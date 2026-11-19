---
id: encoding-allowed-transitions
title: "Encoding allowed transitions"
summary: "The transition function of the last lesson returns the state unchanged for an event that a state cannot handle, which is a silent no-op. This lesson tightens that into a compile error by encoding the whole transition table as a type. It is a nested object type in which each state maps the events that it accepts to the state that each one leads to. A generic `send<S, E>(state: S, event: E): Graph[S][E]` reads it. Its constraint `E extends keyof Graph[S]` makes `tsc` reject an event that a state does not accept, and its return type is the exact next state as a literal. The lesson captures the errors that this buys and is honest about the case that the typed table cannot cover."
minutes: 28
objectives:
  - "Encode the transition table as a nested object type keyed by state and then by event"
  - "Represent a terminal state as the empty object type, whose `keyof` is `never`"
  - "Write a generic `send<S, E>` constrained by `keyof Graph` and `keyof Graph[S]`"
  - "Return the exact next state as a literal through the indexed access `Graph[S][E]`"
  - "Read the four compiler errors that illegal calls now produce"
  - "Know when the typed table applies, and when the `switch` at runtime is the right tool"
sources:
  - title: "TypeScript Handbook: Keyof Type Operator"
    url: https://www.typescriptlang.org/docs/handbook/2/keyof-types.html
  - title: "TypeScript Handbook: Indexed Access Types"
    url: https://www.typescriptlang.org/docs/handbook/2/indexed-access-types.html
  - title: "TypeScript Handbook: Generics (generic constraints)"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html#generic-constraints
resources:
  - title: "TypeScript Handbook: Everyday Types (the object type and `{}`)"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#the-object-type
    kind: reference
    note: "Why `{}`, as the entry of a state, has no keys, so that its `keyof` is `never`. That is how a terminal state rejects every event."
  - title: "TypeScript Handbook: Generics (using type parameters in constraints)"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html#using-type-parameters-in-generic-constraints
    kind: reference
    note: "The pattern `E extends keyof Graph[S]`, one type parameter constrained by another, which is exactly how the second argument is tied to the first."
---

## A no-op is not a guarantee

The `transition` function from the last lesson is lenient by design. Send a `draft` an event that it does not handle, and it returns `draft` unchanged. That is the right behavior when events arrive at runtime from the outside world, because a stray click should not crash the machine. But it means that the type system says nothing about which events a state accepts. `transition("draft", { type: "publish" })` compiles cleanly, and you discover the mistake only by noticing that the state did not move.

This lesson takes the opposite stance for the calls that can be checked at compile time. It encodes the transition table itself as a type, so that `send("draft", "publish")` is a compile error instead of a no-op. The two approaches complement each other, and the last section says which one to reach for. First, the table.

## The table as a type

A transition table maps a state and an event to the next state. A nested object type expresses exactly that. The outer keys are the states. The value of each state is an object whose keys are the events that it accepts and whose values are the next states.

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

$ tsx encode.ts
inReview
rejected
```

Two things live together in this file. `Graph` is a type, the rules with no values. `graph` is a value of that type, the same table at runtime, and `send` indexes into it to return the actual next state. The entry for `published` is `{}`, the empty object type, which makes it a terminal state that accepts no events.

`send("draft", "submit")` returns `"inReview"`, and `send("inReview", "reject")` returns `"rejected"`, the strings from the table. What matters more than the values is the types that the compiler gave `a` and `b`. `a` has the literal type `"inReview"`, not `string`, and the next sections show what that buys.

## The signature does the work

Every guarantee in this lesson comes from one signature, so it is worth reading slowly.

```ts
function send<S extends keyof Graph, E extends keyof Graph[S]>(
  state: S,
  event: E,
): Graph[S][E]
```

- `S extends keyof Graph` limits the first type parameter to the keys of `Graph`, which are the five names of the states, `"draft" | "inReview" | "approved" | "rejected" | "published"`. A string that is not a state is rejected. [[keyof-and-indexed-access]] covers `keyof`.
- `E extends keyof Graph[S]` limits the second type parameter to the keys of the entry for this state. `Graph[S]` is an indexed access. For `S = "draft"` it is `{ submit: "inReview" }`, whose `keyof` is `"submit"`. So the events that you may pass are computed for each state, and this is the line that ties the event to the state.
- The return type `Graph[S][E]` indexes twice, into the state and then into the event, and lands on the exact literal of the next state. For `send("draft", "submit")` that is `Graph["draft"]["submit"]`, which is the single literal `"inReview"`, not `string` and not `MachineState`.

`S` and `E` are inferred from the arguments, so calling `send` with string literals resolves the whole chain at compile time. [[generic-constraints-and-defaults]] covers the mechanism that lets the constraint of one type parameter mention another.

## Four errors you now get

The payoff is that four distinct mistakes become compile errors. `encode-bad.ts` puts them in one file, one call each. It declares `graph` instead of building it, because only the types matter here.

```console runnable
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

// "archived" is not a state at all.
send("archived", "submit")
// "publish" is not an event that the draft state accepts.
send("draft", "publish")
// published accepts no events at all.
send("published", "submit")
// The result type is the exact next state, so a wrong annotation is caught.
const wrong: "draft" = send("inReview", "approve")
console.log(wrong)
EOF

$ tsc --noEmit encode-bad.ts
encode-bad.ts(17,6): error TS2345: Argument of type '"archived"' is not assignable to parameter of type 'keyof Graph'.
encode-bad.ts(19,15): error TS2345: Argument of type '"publish"' is not assignable to parameter of type '"submit"'.
encode-bad.ts(21,19): error TS2345: Argument of type '"submit"' is not assignable to parameter of type 'never'.
encode-bad.ts(23,7): error TS2322: Type '"approved"' is not assignable to type '"draft"'.
```

Each line is one mistake, and the column points at the argument or the name that is wrong.

- Line 17 sends a state that does not exist. `"archived"` is not one of the keys of `Graph`, so TS2345 says that it is not assignable to `keyof Graph`.
- Line 19 sends the wrong event. With `S` inferred as `"draft"`, the parameter `E` is limited to `keyof Graph["draft"]`, which is only `"submit"`. So `"publish"` is rejected with TS2345, and the message names the only event that `draft` accepts.
- Line 21 sends an event to a terminal state. `Graph["published"]` is `{}`, and `keyof {}` is `never`. The parameter type is `never`, so every event is rejected, and TS2345 says `not assignable to parameter of type 'never'`. A state with no transitions out accepts nothing, and the type says so. [[the-top-and-bottom]] explains why `never` is the type with no values, and so with no valid argument.
- Line 23 assumes the wrong result. `send("inReview", "approve")` is legal and returns `"approved"`, but the variable is annotated `"draft"`, so TS2322 says that `'"approved"' is not assignable to type '"draft"'`. The return type is the precise literal, so the compiler knows the next state statically and catches a wrong assumption about where a transition leads.

None of these needed a check at runtime, a test or a comment. The table is the single source of truth, and the signature turns every departure from it into a `tsc` error.

```quiz
id: eat-keyof-per-state
question: "In `send<S extends keyof Graph, E extends keyof Graph[S]>`, why is the second parameter constrained to `keyof Graph[S]` instead of a fixed union of all the event names?"
options:
  - text: "The events that you may pass are exactly the ones that the state accepts, because `keyof Graph[S]` is computed from the specific state `S`, while a fixed union would allow any event in any state"
    correct: true
  - "`keyof Graph[S]` runs faster than a union, because the compiler caches it"
  - "A fixed union of event names is not legal TypeScript, because a constraint must use `keyof`"
  - "It makes `S` optional, because `E` can be inferred on its own"
explain: "`Graph[S]` is the entry for whichever state was inferred, and its `keyof` is the set of legal events of that state. Constraining `E` to it ties the event to the state. A fixed union of every event name would accept `approve` in the `draft` state, which is the error that the table exists to prevent."
```

```quiz
id: eat-empty-never
question: "Why does `send(\"published\", \"submit\")` fail with `not assignable to parameter of type 'never'`?"
options:
  - text: "No value is assignable to the event parameter, because `Graph[\"published\"]` is `{}` and `keyof {}` is `never`, which is exactly how a terminal state rejects every event"
    correct: true
  - "`published` is misspelled in the table, because the error names the type `never`"
  - "`submit` is not a string literal, because the call passes it as a `string`"
  - "The compiler gave up, because `never` is the type that it falls back to"
explain: "The empty object type has no keys, so its `keyof` is `never`. A parameter typed `never` accepts no argument at all, which models a terminal state precisely, because there is nothing that you can send it."
```

## When the table is the wrong tool

The typed table rejects an illegal transition only when the state and the event are known literals at the call site. That is perfect for a sequence written out in code, such as a setup script, a migration or a test. But events usually arrive at runtime, typed as the whole union. `dynamic.ts` tries to route such an event through `send`.

```console runnable
$ cat > dynamic.ts <<'EOF'
type MachineState = "draft" | "inReview" | "approved" | "rejected" | "published"
type MachineEvent =
  | { type: "submit" }
  | { type: "approve"; by: string }
  | { type: "reject"; reason: string }
  | { type: "revise" }
  | { type: "publish" }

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

// A live event loop knows only the unions, not the literals.
function handle(state: MachineState, event: MachineEvent) {
  return send(state, event.type)
}
EOF

$ tsc --noEmit dynamic.ts
dynamic.ts(26,22): error TS2345: Argument of type '"approve" | "publish" | "reject" | "revise" | "submit"' is not assignable to parameter of type 'never'.
  Type '"approve"' is not assignable to type 'never'.
```

Inside `handle`, `state` is any `MachineState`, so `S` is inferred as the whole union of states. `Graph[S]` is then the union of all five entries, and the `keyof` of a union of object types holds only the keys that every member shares. The states share no events, and `published` has none at all, so the event parameter becomes `never`. The first line shows `event.type`, the union of all five events, failing against it. The indented line names the first event that does not fit, `"approve"`.

So the generic `send` is not the tool for a live loop of events. The `transition` switch from the last lesson is, because it narrows on the actual state at runtime and handles whatever event arrives. Use the typed table where the transitions are fixed and known, and the switch where they are dynamic. A real machine often carries both. The switch runs it, and the table proves in tests that illegal transitions do not compile, as the last lesson of this module shows.

## Mistakes

```mistakes
- **Passing values typed as unions to `send`.** In `send(state, event.type)`, with `state` typed `MachineState`, the event parameter is `keyof Graph[MachineState]`, which is `never`, so the call is TS2345. The typed table is for call sites with literals. Use the `switch` for events that arrive while the program runs.
- **Writing a terminal state as `published: never` instead of `published: {}`.** No object fits `never`, so the value `published: {}` becomes TS2322. Worse, `keyof never` is `string | number | symbol`, so `send("published", "submit")` compiles. `{}` has no keys, and its `keyof` is `never`, which is what rejects every event.
- **Annotating the return type of `send` as `MachineState`.** That throws away the precision. The point is that `Graph[S][E]` is the exact literal of the next state, so a wrong assumption about the target is caught. Let the indexed access be the return type.
- **Letting the value `graph` drift from the type `Graph`.** Annotate the constant as `const graph: Graph`. Then a transition in the type that the value lacks is TS2741, and a transition in the value that the type lacks is TS2353. The type and the table at runtime must agree.
- **Reaching for the table when a `switch` is clearer.** For a small machine driven by live events, the exhaustive `switch` reads better and handles the dynamic case. The typed table earns its keep when you want illegal transitions to be compile errors at known call sites.
```

## Practice

```task
id: eat-media-player
title: Encode the transitions of a media player in a type
goal: |
  Work in `~/lab/state-machine/task-player`. A media player has three
  states, `idle`, `playing` and `paused`, and three events, `play`, `pause`
  and `stop`. In `player.ts`, encode the table as a type and read it with a
  generic.

  - `type Graph` holds the table. `idle` accepts `play`, which leads to
    `"playing"`. `playing` accepts `pause`, which leads to `"paused"`, and
    `stop`, which leads to `"idle"`. `paused` accepts `play`, which leads to
    `"playing"`, and `stop`, which leads to `"idle"`.
  - `const graph: Graph` is the same table as a value.
  - `function go<S extends keyof Graph, E extends keyof Graph[S]>(state: S, event: E): Graph[S][E]`
    returns `graph[state][event]`.

  Finish by logging `go("idle", "play")` and then `go("playing", "stop")`.

  The first check runs `tsx player.ts` and expects `playing` and then
  `idle`. The second runs `tsc --noEmit player.ts` and prints `clean` when
  the output has no `error TS` line. The third checks that `player.ts`
  contains `keyof Graph[S]` and `Graph[S][E]`.
setup: |
  mkdir -p /home/learner/lab/state-machine/task-player
hints:
  - 'Each state is a key of `Graph`, and its value is an object that maps each event to the literal of its next state.'
  - 'The generic signature is `<S extends keyof Graph, E extends keyof Graph[S]>` returning `Graph[S][E]`.'
  - 'A state that accepts two events lists both, as in `playing: { pause: "paused"; stop: "idle" }`.'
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
