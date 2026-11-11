---
id: state-machines-in-types
title: "State machines in types"
summary: "A state machine is a set of states and the transitions allowed between them, and you can encode that rulebook in a type so that an illegal transition is a compile error, not a runtime bug. This lesson models the transitions as an object type mapping each state to the states reachable from it, writes a `go` function whose parameter and return types are computed from that map, and chains valid moves through it — then shows the compiler rejecting `idle → success` because the map says `idle` only goes to `loading`. The rulebook lives in one type; every call site is checked against it for free."
minutes: 25
objectives:
  - "Model a state machine's transitions as an object type `{ state: nextStates }`"
  - "Look up the states reachable from a state with an indexed access `Map[S]`"
  - "Write a `go` function whose `to` parameter is constrained to the legal next states"
  - "Chain valid transitions and have each step checked by the compiler"
  - "See an illegal transition rejected as a type error at the call site"
sources:
  - title: "TypeScript Handbook: Indexed Access Types"
    url: https://www.typescriptlang.org/docs/handbook/2/indexed-access-types.html
  - title: "TypeScript Handbook: Generic Constraints"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html#generic-constraints
resources:
  - title: "TypeScript Handbook: keyof Type Operator"
    url: https://www.typescriptlang.org/docs/handbook/2/keyof-types.html
    kind: docs
    note: "`S extends keyof Transitions` constrains the current state to a key of the transition map. The `keyof` operator is covered fully in [[keyof-and-indexed-access]]."
  - title: "TypeScript Handbook: Literal Types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#literal-types
    kind: reference
    note: "Each state is a string literal type, and the transition map's values are unions of literals. This is the reference for literal and union-of-literal types that the machine is built from."
---

## A rulebook as a type

A finite state machine is two things: a set of states, and the rule for which state can follow which. A loader might be `idle`, then `loading`, then either `success` or `failure`, and from either of those back to `idle`. Written as prose that is easy to get wrong; written as a type it becomes a rulebook the compiler enforces. Model it as an object type whose keys are the states and whose values are the states reachable from each:

```text
type Transitions = {
  idle: "loading"
  loading: "success" | "failure"
  success: "idle"
  failure: "idle"
}
```

Each entry is "from this state, you may go to these." `idle` goes only to `loading`; `loading` goes to `success` or `failure`. To ask "what can follow state `S`?" is a plain indexed access, `Transitions[S]`. Wrap it in a named helper and probe what it returns for `loading`:

```console runnable
$ mkdir -p ~/lab/type-level-programming

$ cd ~/lab/type-level-programming

$ cat > next.ts <<'EOF'
type Transitions = {
  idle: "loading"
  loading: "success" | "failure"
  success: "idle"
  failure: "idle"
}
type Next<S extends keyof Transitions> = Transitions[S]

const n: Next<"loading"> = "idle"
EOF

$ tsc --noEmit next.ts
next.ts(9,7): error TS2322: Type '"idle"' is not assignable to type '"failure" | "success"'.
```

`Next<"loading">` resolved to `"failure" | "success"` — the exact set the map allows after `loading`, and nothing else. (The compiler prints union members in its own sorted order, so `"failure"` comes first.) Assigning `"idle"` is rejected because `idle` is not a legal successor of `loading`. The rulebook is already doing its job at the type level.

## A move that only accepts legal transitions

Now turn the lookup into a function. `go(from, to)` should accept a `to` only if the map says it is reachable from `from`. Two type parameters do it: `S` is the current state, and `T` is constrained to `Next<S>` — so the second argument cannot be anything the map disallows. Returning `T` (not the wider `Next<S>`) keeps the result pinned to the exact state you moved to, which is what lets moves chain:

```console runnable
$ cat > machine.ts <<'EOF'
type Transitions = {
  idle: "loading"
  loading: "success" | "failure"
  success: "idle"
  failure: "idle"
}
type Next<S extends keyof Transitions> = Transitions[S]

function go<S extends keyof Transitions, T extends Next<S>>(from: S, to: T): T {
  return to
}

const a = go("idle", "loading")
const b = go(a, "success")
const c = go(b, "idle")
console.log(a, b, c)
EOF

$ tsc --noEmit machine.ts

$ node machine.ts
loading success idle
```

Follow the chain. `go("idle", "loading")` is allowed — `loading` is `Next<"idle">` — and returns the literal `"loading"`, so `a` has type `"loading"`. That feeds the next call: `go(a, "success")` checks `"success"` against `Next<"loading">` (`"success" | "failure"`), passes, and returns `"success"`. Then `go(b, "idle")` checks `"idle"` against `Next<"success">` (`"idle"`), passes. Every hop is validated against the map, and the runtime simply returns each target, printing `loading success idle`. The type parameter `T` carries the exact state forward so the next call knows where it is.

```quiz
id: smt-next
question: "Given the map above, what is `Next<\"success\">`?"
options:
  - text: "`\"idle\"` — the only state the map lists as reachable from `success`"
    correct: true
  - "`\"loading\"`"
  - "`\"success\" | \"failure\"`"
  - "`never`"
explain: "`Next<S>` is the indexed access `Transitions[S]`. The map's `success` entry is `\"idle\"`, so `Next<\"success\">` is `\"idle\"` — the machine returns to idle after a success."
```

## The illegal move is a compile error

The whole point is what happens when you try a transition the map forbids. Ask to go straight from `idle` to `success`:

```console runnable
$ cat > illegal.ts <<'EOF'
type Transitions = {
  idle: "loading"
  loading: "success" | "failure"
  success: "idle"
  failure: "idle"
}
type Next<S extends keyof Transitions> = Transitions[S]

function go<S extends keyof Transitions, T extends Next<S>>(from: S, to: T): T {
  return to
}

const bad = go("idle", "success")
EOF

$ tsc --noEmit illegal.ts
illegal.ts(13,24): error TS2345: Argument of type '"success"' is not assignable to parameter of type '"loading"'.
```

`go("idle", "success")` fixes `S = "idle"`, so `T` is constrained to `Next<"idle">`, which is `"loading"`. The argument `"success"` is not assignable to `"loading"`, and the compiler says so with `TS2345` — pointing at the exact call. There is no runtime check, no test, no assertion: the transition rulebook is a type, and every call in the program is measured against it when you compile. Change the map and every call site is re-checked against the new rules automatically.

```quiz
id: smt-illegal
question: "Why is `go(\"idle\", \"success\")` a compile error while `go(\"idle\", \"loading\")` is fine?"
options:
  - text: "`go`'s second type parameter is constrained to `Next<\"idle\">`, which is `\"loading\"`; `\"success\"` is not assignable to it"
    correct: true
  - "`\"success\"` is not a valid string literal"
  - "`go` can only be called once per program"
  - "The runtime throws when it sees an illegal state"
explain: "The constraint `T extends Next<S>` ties the `to` argument to the states the map allows from `from`. With `from = \"idle\"`, the only legal `to` is `\"loading\"`, so `\"success\"` fails the constraint at compile time. Nothing runs; the error is at the call site."
```

```mistakes
- **Returning `Next<S>` instead of the exact `T`.** If `go` returns the wider `Next<S>`, the result is a union like `\"success\" | \"failure\"`, and the next call cannot tell which state you are actually in. Carry the precise state with a second type parameter `T extends Next<S>` and return `T`.
- **Letting states widen to `string`.** If the map's keys or a state value infer as `string`, the constraints collapse and every transition is allowed. Keep the states as string literals — define the map with literal values, and pass literal arguments (or `as const`).
- **Modelling transitions as a runtime `if/switch` only.** A runtime guard catches a bad transition when that line executes, in production. Encoding the map as a type catches it at every call site when you compile, before anything runs. Use both if you like, but the type is the cheaper net.
- **Forgetting a terminal state needs an entry.** Every state used as a `from` must be a key of the map, or `S extends keyof Transitions` rejects it. A truly terminal state can map to `never` to say \"no transitions out.\"
```

## Practice

```task
id: smt-doorway
title: Model a door and make an illegal move fail
goal: |
  Work in `~/lab/type-level-programming`. Write `door.ts` modelling a door with `type Doors = { open: "closed"; closed: "open" | "locked"; locked: "closed" }`, a `type Next<S extends keyof Doors> = Doors[S]`, and `function go<S extends keyof Doors, T extends Next<S>>(from: S, to: T): T { return to }`. Then make two legal moves — `closed → locked` and `locked → closed` — and print them:

  ```
  locked closed
  ```

  A move like `open → locked` must not type-check, because the map only lets `open` go to `closed`.
setup: |
  mkdir -p /home/learner/lab/type-level-programming
hints:
  - 'The map values are unions of the reachable states: `closed: "open" | "locked"`.'
  - 'Constrain the target: `T extends Next<S>`, and return `T`.'
  - 'Start from `"closed"`, go to `"locked"`, then back to `"closed"`.'
checks:
  - name: The file type-checks cleanly under strict
    run: cd /home/learner/lab/type-level-programming && tsc --noEmit --strict door.ts && echo clean
    expect: clean
  - name: go constrains the target to the next states
    run: cd /home/learner/lab/type-level-programming && grep -q 'T extends Next<S>' door.ts && echo ok
    expect: ok
  - name: It prints the two legal moves
    run: cd /home/learner/lab/type-level-programming && node door.ts
    expect: locked closed
solution: |
  cd ~/lab/type-level-programming
  cat > door.ts <<'EOF'
  type Doors = { open: "closed"; closed: "open" | "locked"; locked: "closed" }
  type Next<S extends keyof Doors> = Doors[S]

  function go<S extends keyof Doors, T extends Next<S>>(from: S, to: T): T {
    return to
  }

  const a = go("closed", "locked")
  const b = go(a, "closed")
  console.log(a, b)
  EOF
  tsc --noEmit --strict door.ts
  node door.ts
```

```task
id: smt-reject
title: Confirm the machine rejects a bad transition
goal: |
  Still in `~/lab/type-level-programming`, write `reject.ts` with the same `Doors`, `Next` and `go`, then add a line that attempts an illegal move — `go("open", "locked")` — and confirm the compiler rejects it. The map allows `open` to go only to `closed`.

  Run `tsc --noEmit reject.ts` and confirm it reports that `"locked"` is not assignable to the parameter type `"closed"`.
setup: |
  mkdir -p /home/learner/lab/type-level-programming
hints:
  - 'Reuse the `Doors` map, `Next`, and `go` from the previous task.'
  - 'The offending line is `const bad = go("open", "locked")`.'
  - 'The check greps the error output for the rejected literal and the expected one.'
checks:
  - name: The illegal transition is a type error naming the expected state
    run: cd /home/learner/lab/type-level-programming && tsc --noEmit reject.ts 2>&1 | grep -q "Argument of type '\"locked\"' is not assignable to parameter of type '\"closed\"'" && echo ok
    expect: ok
solution: |
  cd ~/lab/type-level-programming
  cat > reject.ts <<'EOF'
  type Doors = { open: "closed"; closed: "open" | "locked"; locked: "closed" }
  type Next<S extends keyof Doors> = Doors[S]

  function go<S extends keyof Doors, T extends Next<S>>(from: S, to: T): T {
    return to
  }

  const bad = go("open", "locked")
  EOF
  tsc --noEmit reject.ts
```
