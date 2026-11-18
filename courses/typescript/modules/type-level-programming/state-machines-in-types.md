---
id: state-machines-in-types
title: "State machines in types"
summary: "A state machine is a set of states and the transitions allowed between them. You can encode that rulebook in a type, so that an illegal transition is a compile error and not a runtime bug. This lesson models the transitions as an object type that maps each state to the states reachable from it. It writes a `go` function whose parameter and return types are computed from that map, chains valid moves through it and shows the compiler rejecting a move from `idle` to `success`, because the map says that `idle` goes only to `loading`. The rulebook lives in one type, and every call site is checked against it at no runtime cost."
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
  - title: "TypeScript Handbook: Generics (Generic Constraints)"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html#generic-constraints
resources:
  - title: "TypeScript Handbook: keyof Type Operator"
    url: https://www.typescriptlang.org/docs/handbook/2/keyof-types.html
    kind: docs
    note: "`S extends keyof Transitions` constrains the current state to a key of the transition map. [[keyof-and-indexed-access]] covers the `keyof` operator in full."
  - title: "TypeScript Handbook: Everyday Types (Literal Types)"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#literal-types
    kind: reference
    note: "Each state is a string literal type, and the transition map's values are unions of literals. This is the reference for literal and union-of-literal types that the machine is built from."
---

## A rulebook as a type

A finite state machine has two parts, a set of states and the rule for which state can follow which. A loader might be `idle`, then `loading`, then either `success` or `failure`, and from either of those back to `idle`. Written as prose, that rule is easy to get wrong. Written as a type, it becomes a rulebook that the compiler enforces. Model it as an object type whose keys are the states and whose values are the states reachable from each one:

```text
type Transitions = {
  idle: "loading"
  loading: "success" | "failure"
  success: "idle"
  failure: "idle"
}
```

Each entry reads "from this state, you may go to these." `idle` goes only to `loading`, and `loading` goes to `success` or `failure`. The question "what can follow state `S`?" is a plain indexed access, `Transitions[S]`. This file wraps it in a named helper and probes what it returns for `loading`:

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

`Next<"loading">` resolved to `"failure" | "success"`, the exact set that the map allows after `loading`. The compiler prints the members of a union in its own order, not in the order of the source, so `"failure"` comes first. The position `(9,7)` points at `n`, and assigning `"idle"` is rejected, because `idle` cannot follow `loading`. The rulebook already does its job at the type level.

## A move that only accepts legal transitions

Now turn the lookup into a function. `go(from, to)` should accept a `to` only if the map says that it is reachable from `from`. Two type parameters do it. `S` is the current state, and `T` is constrained to `Next<S>`, so the second argument cannot be anything that the map forbids. Returning `T`, and not the wider `Next<S>`, keeps the result fixed to the exact state you moved to, so that each move can feed the next:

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

Follow the chain. `go("idle", "loading")` is allowed, because `"loading"` is `Next<"idle">`, and it returns the literal `"loading"`, so `a` has the type `"loading"`. That feeds the next call. `go(a, "success")` checks `"success"` against `Next<"loading">`, which is `"success" | "failure"`, and returns `"success"`. Then `go(b, "idle")` checks `"idle"` against `Next<"success">`, which is `"idle"`. Every move passes the check against the map, so `tsc` prints nothing. At runtime, `go` returns each target, and the program prints `loading success idle`. The type parameter `T` carries the exact state forward, so the next call knows where it is.

```quiz
id: smt-next
question: "Given the map above, what is `Next<\"success\">`?"
options:
  - text: "`\"idle\"`, because the map lists only `idle` as reachable from `success`"
    correct: true
  - "`\"loading\"`, because a finished machine starts loading again"
  - "`\"success\" | \"failure\"`, because `success` is one of the results of `loading`"
  - "`never`, because `success` is a final state"
explain: "`Next<S>` is the indexed access `Transitions[S]`. The map's `success` entry is `\"idle\"`, so `Next<\"success\">` is `\"idle\"`. The machine returns to idle after a success."
```

## The illegal move is a compile error

What matters most is a transition that the map forbids. This file asks to go straight from `idle` to `success`:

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

`go("idle", "success")` fixes `S = "idle"`, so `T` is constrained to `Next<"idle">`, which is `"loading"`. The argument `"success"` is not assignable to `"loading"`, and the compiler reports `TS2345`. The position `(13,24)` points at the argument `"success"`. There is no runtime check, test or assertion here. The rulebook is a type, and every call in the program is measured against it when you compile. Change the map, and every call site is checked against the new rules.

```quiz
id: smt-illegal
question: "Why is `go(\"idle\", \"success\")` a compile error while `go(\"idle\", \"loading\")` is fine?"
options:
  - text: "The second type parameter of `go` is constrained to `Next<\"idle\">`, which is `\"loading\"`, so `\"success\"` is not assignable to it"
    correct: true
  - "`\"success\"` is not a state, because the map does not list it as a key"
  - "`go` can be called only once per program, because the first call fixes `S`"
  - "The runtime throws on an illegal state, because `go` checks the map when it runs"
explain: "The constraint `T extends Next<S>` ties the `to` argument to the states that the map allows from `from`. With `from = \"idle\"`, the only legal `to` is `\"loading\"`, so `\"success\"` fails the constraint at compile time. Nothing runs, and the error is at the call site."
```

```mistakes
- **Returning `Next<S>` instead of the exact `T`.** If `go` returns the wider `Next<S>`, a move from `loading` returns `"success" | "failure"`, and the next call accepts any state that is reachable from either one. Carry the exact state with a second type parameter `T extends Next<S>`, and return `T`.
- **Letting the states widen to `string`.** If the map's values are typed `string`, as in `Record<string, string>`, then every transition is allowed. Keep the states as string literals in the map. A state held in a `let` variable widens to `string` as well, and `go` then rejects it with `TS2345`, so keep state variables `const` or annotate them with the union of states.
- **Modeling transitions only as a runtime `if` or `switch`.** A runtime guard catches a bad transition only when that line runs, which may be in production. Encoding the map as a type catches it at every call site when you compile, before anything runs. You can use both, but the type catches the mistake earlier.
- **Forgetting that a terminal state needs an entry.** Every state used as a `from` must be a key of the map, or `S extends keyof Transitions` rejects it. A terminal state can map to `never`, which says that no transition leaves it.
```

## Practice

```task
id: smt-doorway
title: Model a door and make an illegal move fail
goal: |
  Work in `~/lab/type-level-programming`. Write `door.ts` with three parts:

  - The map `type Doors = { open: "closed"; closed: "open" | "locked"; locked: "closed" }`.
  - The lookup `type Next<S extends keyof Doors> = Doors[S]`.
  - The move `function go<S extends keyof Doors, T extends Next<S>>(from: S, to: T): T { return to }`.

  Then make two legal moves, from `closed` to `locked` and from `locked` back to `closed`, and print the two results. A move from `open` to `locked` must not type-check, because the map lets `open` go only to `closed`.

  `door.ts` must type-check under `strict`. The check looks for `T extends Next<S>`, and the output of `node door.ts` must be exactly:

  ```
  locked closed
  ```
setup: |
  mkdir -p /home/learner/lab/type-level-programming
hints:
  - 'The map values are unions of the reachable states: `closed: "open" | "locked"`.'
  - 'Constrain the target with `T extends Next<S>`, and return `T`.'
  - 'Start from `"closed"`, go to `"locked"` and then back to `"closed"`.'
checks:
  - name: The file type-checks under strict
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
  Work in `~/lab/type-level-programming`. Write `reject.ts` with the same `Doors`, `Next` and `go`, and add a line that tries the illegal move `go("open", "locked")`. The map allows `open` to go only to `closed`.

  The check runs `tsc --noEmit reject.ts`, and its output must say that `"locked"` is not assignable to the parameter type `"closed"`.
setup: |
  mkdir -p /home/learner/lab/type-level-programming
hints:
  - 'Reuse the `Doors` map, `Next` and `go` from the previous task.'
  - 'The illegal line is `const bad = go("open", "locked")`.'
  - 'The check searches the `tsc` output for the rejected literal and the expected one.'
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
