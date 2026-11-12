---
id: when-to-use-which
title: When to use which
summary: "After four lessons of mechanics, the choice between an interface and a type alias comes down to one rule of thumb: use an interface for an object shape, especially a public one others extend or implement, and use an alias for everything that is not a plain object shape — unions, tuples, functions, mapped and conditional types, and primitives. This lesson states the rule, walks the three forces behind it (what each can express, how they merge, how errors read), and shows the few cases where the rule bends."
minutes: 20
objectives:
  - "State the rule: interfaces for object shapes and public API, aliases for the rest"
  - "Use an alias when the type is not an object shape — a union, tuple, function or primitive"
  - "Weigh interface merging as an asset for public API and a hazard for local shapes"
  - "Recall that `extends` gives earlier, more local errors than an intersection"
  - "Know the cases where the rule bends and consistency wins"
sources:
  - title: "TypeScript Handbook: Differences Between Type Aliases and Interfaces"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#differences-between-type-aliases-and-interfaces
  - title: "TypeScript Handbook: Type Aliases"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#type-aliases
resources:
  - title: "TypeScript Handbook: Objects"
    url: https://www.typescriptlang.org/docs/handbook/2/objects.html
    kind: docs
    note: "The object-types chapter the interface half of the rule rests on — property modifiers, extending, and the shapes an interface is built to describe."
  - title: "TypeScript Handbook: Everyday Types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html
    kind: reference
    note: "Where the handbook itself states the heuristic: reach for an interface first, fall back to a type alias when you need features an interface does not have."
---

## The rule of thumb

> **Use an `interface` for an object shape — most of all a public one that others `extends` or `implements`. Use a `type` alias for everything that is not a plain object shape.**

That one sentence resolves the great majority of cases. If you are describing the shape of an object and nothing about it demands alias-only features, an interface is the default. The moment the type is a union, a tuple, a function signature, a mapped or conditional type, or a primitive synonym, the interface cannot express it and the alias is your only choice. The rest of this lesson is the *why* behind the rule — three forces, in order of how often they decide.

## Force 1: what each can express

This is the hard constraint, and it settles every case where it applies. An interface describes an object shape and nothing else. An alias names any type. So the types an interface simply cannot be are automatically aliases:

```console runnable
$ mkdir -p ~/lab/type-aliases-vs-interfaces/choosing

$ cd ~/lab/type-aliases-vs-interfaces/choosing

$ cat > only-alias.ts <<'EOF'
type Result = "ok" | "error"        // a union
type Pair = [string, number]        // a tuple
type Handler = (e: string) => void  // a function
type Id = string                    // a primitive synonym

const r: Result = "ok"
const p: Pair = ["x", 1]
const h: Handler = (e) => console.log(e)
const id: Id = "u_1"
h(r + ":" + p[1] + ":" + id)
EOF

$ node only-alias.ts
ok:1:u_1
```

None of these four is an object shape, so none can be an interface. Whenever the type you are naming is one of these, the decision is already made — reach for `type`. The interface-versus-alias debate only genuinely *starts* when the type is an object shape, where both are legal.

## Force 2: merging — asset or hazard

For object shapes, the decisive difference is merging, from the declaration-merging lesson. Interfaces are open: a later same-name declaration adds to them. This is exactly what you want for a **public API** that consumers may need to augment — a library's types, the global scope, an extensible plugin shape. Consumers can add members through module augmentation without you changing your source.

For a **local, internal shape**, that same openness is a mild hazard: a name collision silently merges instead of erroring, and you lose the duplicate-identifier safety net an alias gives. So the merging force points the same way as the headline rule — interfaces for public, extensible surfaces; and for throwaway local shapes it is a wash that consistency (below) can settle. An alias, being closed, is the safer pick when you specifically want a name that can be defined exactly once:

```console runnable
$ cat > closed.ts <<'EOF'
type InternalConfig = { retries: number }
type InternalConfig = { timeout: number }
EOF

$ tsc --noEmit closed.ts
closed.ts(1,6): error TS2300: Duplicate identifier 'InternalConfig'.
closed.ts(2,6): error TS2300: Duplicate identifier 'InternalConfig'.
```

The alias catches the accidental redeclaration immediately. An interface of the same name would have merged the two shapes in silence.

## Force 3: error quality on combination

The third, smaller force is error quality when you combine shapes, from the previous lesson. An interface's `extends` reports a conflicting member at the declaration with `TS2430`, naming the property; an alias intersection folds the conflict into `never` and fails later with a cryptic `TS2322`. For object shapes you build up from parts, `extends` gives the earlier, clearer error — another small weight on the interface side of the shape decision.

```quiz
id: wtu-not-object
question: "You need to name the type `\"small\" | \"large\"`. Interface or alias?"
options:
  - text: "Alias — a union is not an object shape, so an interface cannot express it"
    correct: true
  - "Interface — always prefer interfaces"
  - "Either works equally"
  - "Neither; unions cannot be named"
explain: "An interface describes object shapes only. A union is not one, so it must be a type alias: `type Size = \"small\" | \"large\"`."
```

```quiz
id: wtu-public-api
question: "You are publishing a library and want consumers to be able to add members to one of your object types. Interface or alias?"
options:
  - text: "Interface — its openness lets consumers augment it through declaration merging"
    correct: true
  - "Alias — it is closed, which is what public types need"
  - "Neither can be extended by a consumer"
  - "Alias, then ask consumers to copy it"
explain: "Interface merging is the mechanism for augmenting a library's or the global's types. A public, extensible object type is the textbook case for an interface."
```

## Where the rule bends

Two honest caveats. First, **consistency within a codebase** can outweigh a marginal call: if a project types all its object shapes as aliases and never relies on merging, matching that style is more valuable than switching to an interface for one shape. The rule is a default, not a mandate. Second, for a purely local object shape that no one extends, implements, or augments, interface and alias are close to interchangeable — pick one and be consistent. The rule earns its keep at the two ends: non-object types are *always* aliases, and public, extensible object shapes are *strongly* interfaces. The middle is yours to settle by taste and house style.

```mistakes
- **Forcing an interface onto a non-object type.** You cannot — a union, tuple, function, or primitive synonym must be an alias. Do not contort a shape to avoid `type`.
- **Using an alias for a public, extensible object type.** Consumers cannot augment a closed alias through merging. If your type is part of an API others build on, an interface serves them better.
- **Treating the rule as absolute.** It is a default. Codebase consistency and purely-local shapes are legitimate reasons to go the other way; just do it deliberately.
- **Switching styles mid-file for no reason.** Mixing interface and alias for similar object shapes with no rationale makes the code read as if the distinction is meaningful when it is not. Be consistent.
```

## Practice

```task
id: wtu-pick-correctly
title: Pick the right tool for four types
goal: |
  Work in `~/lab/type-aliases-vs-interfaces/choosing`. Write `picks.ts` that declares four named types, each with the tool the rule of thumb requires:

  - `Mode` for the union `"read" | "write"` (alias — not an object shape),
  - `Coord` for the tuple `[number, number]` (alias — not an object shape),
  - `User` for the object shape `{ name: string; mode: Mode }` (interface),
  - `Reducer` for the function type `(acc: number, n: number) => number` (alias).

  Declare one value of each and print `user.name + ":" + user.mode + ":" + reduce(1, 2)` where `reduce` is your `Reducer` that adds its arguments. It must type-check and print:

  ```
  Ada:read:3
  ```
setup: |
  mkdir -p /home/learner/lab/type-aliases-vs-interfaces/choosing
hints:
  - 'The three non-object types (`Mode`, `Coord`, `Reducer`) must be `type` aliases.'
  - '`User` is an object shape, so declare it with `interface User { ... }`.'
  - 'Your `Reducer` value: `const reduce: Reducer = (acc, n) => acc + n`.'
checks:
  - name: The four types are used and it runs
    run: cd /home/learner/lab/type-aliases-vs-interfaces/choosing && node picks.ts
    expect: "Ada:read:3"
  - name: User is an interface and the non-object types are aliases
    run: cd /home/learner/lab/type-aliases-vs-interfaces/choosing && grep -qE 'interface User' picks.ts && grep -qE 'type Mode' picks.ts && grep -qE 'type Reducer' picks.ts && echo ok
    expect: ok
  - name: It type-checks cleanly
    run: cd /home/learner/lab/type-aliases-vs-interfaces/choosing && tsc --noEmit picks.ts && echo clean
    expect: clean
solution: |
  cd ~/lab/type-aliases-vs-interfaces/choosing
  cat > picks.ts <<'EOF'
  type Mode = "read" | "write"
  type Coord = [number, number]
  type Reducer = (acc: number, n: number) => number

  interface User {
    name: string
    mode: Mode
  }

  const user: User = { name: "Ada", mode: "read" }
  const spot: Coord = [0, 0]
  const reduce: Reducer = (acc, n) => acc + n
  console.log(user.name + ":" + user.mode + ":" + reduce(1, 2))
  EOF
  node picks.ts
```
