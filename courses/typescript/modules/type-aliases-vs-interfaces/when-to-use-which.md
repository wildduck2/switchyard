---
id: when-to-use-which
title: When to use which
summary: "After four lessons of mechanics, the choice between an interface and a type alias comes down to one rule of thumb. Use an interface for an object shape, especially a public one that others extend or implement, and use an alias for everything that is not a plain object shape, such as unions, tuples, functions, mapped and conditional types and primitives. This lesson states the rule, walks through the three forces behind it, which are what each can express, how they merge and how their errors read, and shows the few cases where the rule bends."
minutes: 20
objectives:
  - "State the rule: interfaces for object shapes and public API, aliases for the rest"
  - "Use an alias when the type is not an object shape, such as a union, tuple, function or primitive"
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
    note: "The object types chapter behind the interface half of the rule, with property modifiers, extending and the shapes an interface is built to describe."
  - title: "TypeScript Handbook: Everyday Types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html
    kind: reference
    note: "Where the handbook states its own heuristic, to use an interface until you need a feature that only a type alias has."
---

## The rule of thumb

> Use an `interface` for an object shape, most of all a public one that others extend or implement. Use a `type` alias for everything that is not a plain object shape.

That one sentence settles most cases. If you are describing the shape of an object and nothing about it needs alias-only features, an interface is the default. When the type is a union, a tuple, a mapped or conditional type or a primitive synonym, an interface cannot express it, and the alias is your only choice. A function type is a borderline case, covered below. The rest of this lesson explains the rule through three forces, in order of how often they decide.

## Force 1: what each can express

This is the hard constraint, and it settles every case where it applies. An interface describes an object shape and nothing else, while an alias names any type. So a type that cannot be an interface has to be an alias:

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

None of these four is a plain object shape. The union, the tuple and the primitive cannot be interfaces at all. The function type could be an interface with a call signature, which [[functions-as-types]] covers, but the one-line alias is the usual form. Whenever the type you are naming is one of these, use `type`. The interface-or-alias question only starts when the type is an object shape, where both are legal.

## Force 2: merging, asset or hazard

For object shapes, the deciding difference is merging, from the declaration merging lesson. Interfaces are open, so a later declaration with the same name adds to them. That is what you want for a public API that consumers may need to augment, such as a library's types, the global scope or a plugin shape meant to be extended. Consumers can add members through module augmentation without you changing your source.

For a local, internal shape, the same openness is a mild hazard. A name collision merges with no error, and you lose the duplicate-identifier check an alias gives you. So merging points the same way as the main rule. It favours interfaces for public shapes that others extend, and for small local shapes it is a draw that consistency can settle, as the last section explains. An alias is closed, so it is the safer pick when you want a name that can be defined only once:

```console runnable
$ cat > closed.ts <<'EOF'
type InternalConfig = { retries: number }
type InternalConfig = { timeout: number }
EOF

$ tsc --noEmit closed.ts
closed.ts(1,6): error TS2300: Duplicate identifier 'InternalConfig'.
closed.ts(2,6): error TS2300: Duplicate identifier 'InternalConfig'.
```

The alias catches the accidental redeclaration at once. Two interfaces with this name would have merged the two shapes with no error.

## Force 3: error quality on combination

The third and smallest force is the quality of errors when you combine shapes, from the previous lesson. An interface's `extends` reports a conflicting member at the declaration with `TS2430` and names the property. An intersection folds the conflict into `never` and fails later with a cryptic `TS2322`. For object shapes you build up from parts, `extends` gives the earlier and clearer error, which adds a little more weight to the interface side.

```quiz
id: wtu-not-object
question: "You need to name the type `\"small\" | \"large\"`. Interface or alias?"
options:
  - text: "Alias, because an interface cannot express a union, which is not an object shape"
    correct: true
  - "Interface, because interfaces are always the better choice"
  - "Either, because both can name any type"
  - "Neither, because a union cannot be given a name"
explain: "An interface describes object shapes only. A union is not one, so it must be a type alias: `type Size = \"small\" | \"large\"`."
```

```quiz
id: wtu-public-api
question: "You are publishing a library and want consumers to be able to add members to one of your object types. Interface or alias?"
options:
  - text: "Interface, because declaration merging lets consumers add members to it"
    correct: true
  - "Alias, because public types need to be closed"
  - "Neither, because a consumer cannot add members to another package's types"
  - "Alias, because consumers can copy it and add their own members"
explain: "Interface merging is how you augment a library's types or the global ones. A public object type that others extend is the standard case for an interface."
```

## Where the rule bends

Two cases bend the rule. First, consistency within a codebase can outweigh a close call. If a project types all its object shapes as aliases and never relies on merging, matching that style is worth more than switching to an interface for one shape, because the rule is a default and not a requirement. Second, for a local object shape that nobody extends, implements or augments, interface and alias are close to interchangeable, so pick one and use it consistently. The rule matters most at the two ends. Types that are not object shapes are written as aliases, and public object shapes that others extend are best as interfaces. The middle is yours to settle by taste and house style.

```mistakes
- **Forcing an interface onto a type that is not an object shape.** A union, a tuple or a primitive synonym has to be an alias. Use `type` for them instead of restructuring the type to fit an interface.
- **Using an alias for a public, extensible object type.** Consumers cannot augment a closed alias through merging. If your type is part of an API others build on, an interface serves them better.
- **Treating the rule as absolute.** It is a default. Consistency with the codebase and purely local shapes are good reasons to go the other way, as long as you do it on purpose.
- **Switching styles mid-file for no reason.** Mixing interfaces and aliases for similar object shapes with no reason makes the code read as if the difference means something when it does not. Pick one and use it consistently.
```

## Practice

```task
id: wtu-pick-correctly
title: Pick the right tool for four types
goal: |
  Work in `~/lab/type-aliases-vs-interfaces/choosing`. Write `picks.ts` that declares four named types, each with the tool the rule of thumb requires:

  - `Mode` for the union `"read" | "write"`, as an alias
  - `Coord` for the tuple `[number, number]`, as an alias
  - `User` for the object shape `{ name: string; mode: Mode }`, as an interface
  - `Reducer` for the function type `(acc: number, n: number) => number`, as an alias

  Declare one value of each, where `reduce` is a `Reducer` that adds its arguments, and print `user.name + ":" + user.mode + ":" + reduce(1, 2)`. It must type-check and print:

  ```
  Ada:read:3
  ```
setup: |
  mkdir -p /home/learner/lab/type-aliases-vs-interfaces/choosing
hints:
  - 'The three types that are not object shapes, `Mode`, `Coord` and `Reducer`, must be `type` aliases.'
  - '`User` is an object shape, so declare it with `interface User { ... }`.'
  - 'Write the `Reducer` value as `const reduce: Reducer = (acc, n) => acc + n`.'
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
