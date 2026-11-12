---
id: avoiding-conditional-soup
title: "Avoiding conditional soup"
summary: "A conditional type is powerful enough to encode almost any type-level logic, which is exactly why it is easy to overuse — a deeply nested chain of `extends ? :` becomes unreadable long before it becomes wrong. This lesson is about restraint: naming the intermediate types a condition tests so each line reads in plain words, replacing a long chain that maps known keys to values with an indexed-access lookup, and recognising the point where a conditional type is the wrong tool and a mapped type or a different design is the right one. The goal is type code a teammate can read."
minutes: 23
objectives:
  - "Name intermediate types instead of inlining long union conditions"
  - "Replace a key-to-value conditional chain with an indexed-access lookup"
  - "Recognise when a conditional type has grown past readability"
  - "Choose a mapped type or lookup over a deep conditional when it fits"
  - "Keep type-level logic as plain as the runtime logic you would accept"
sources:
  - title: "TypeScript Handbook: Conditional Types"
    url: https://www.typescriptlang.org/docs/handbook/2/conditional-types.html
  - title: "TypeScript Handbook: Indexed Access Types"
    url: https://www.typescriptlang.org/docs/handbook/2/indexed-access-types.html
resources:
  - title: "TypeScript Handbook: Mapped Types"
    url: https://www.typescriptlang.org/docs/handbook/2/mapped-types.html
    kind: reference
    note: "When a conditional chain is really transforming every key of an object, a mapped type says it in one line. The module [[mapped-types]] is the tool this lesson points you toward."
  - title: "TypeScript Handbook: Type Aliases"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#type-aliases
    kind: docs
    note: "Naming an intermediate type is just a type alias. The cheapest readability win in type code is giving a union or a shape a name before you test it."
---

## Name what you test

The fastest way a conditional turns to soup is inlining a big union into the condition. Here the "is it a primitive?" test spells out all seven primitives on one line, and the reader has to parse the whole union before they reach the question:

```text
type Describe<T> =
  T extends string | number | boolean | bigint | symbol | null | undefined
    ? "primitive"
    : T extends unknown[] ? "array" : "object"
```

Give the union a name and the condition reads like a sentence:

```console runnable
$ mkdir -p ~/lab/conditional-types

$ cd ~/lab/conditional-types

$ cat > describe.ts <<'EOF'
type Primitive = string | number | boolean | bigint | symbol | null | undefined
type Describe<T> =
  T extends Primitive ? "primitive" :
  T extends unknown[] ? "array" :
  "object"

const p: Describe<number> = "x"
const a: Describe<string[]> = "x"
const o: Describe<{ id: 1 }> = "x"
EOF

$ tsc --noEmit describe.ts
describe.ts(7,7): error TS2322: Type '"x"' is not assignable to type '"primitive"'.
describe.ts(8,7): error TS2322: Type '"x"' is not assignable to type '"array"'.
describe.ts(9,7): error TS2322: Type '"x"' is not assignable to type '"object"'.
```

Same results — `Describe<number>` is `"primitive"`, `Describe<string[]>` is `"array"`, `Describe<{ id: 1 }>` is `"object"` — but `T extends Primitive` tells the reader *what* is being asked without making them decode a seven-member union first. The named alias costs one line and buys clarity at every use. Naming the thing you test is the single highest-value habit in type code.

```quiz
id: cs-name
question: "Why extract `type Primitive = string | number | ...` instead of inlining the union in the condition?"
options:
  - text: "The condition `T extends Primitive` reads as intent, and the name is reusable"
    correct: true
  - "It changes the resolved type to be more precise"
  - "Inlining a union in a condition is a syntax error"
  - "It makes the conditional distribute differently"
explain: "Naming the union is purely for readability and reuse — the resolved type is identical. `T extends Primitive` states the question; a seven-member inline union makes the reader decode it first."
```

## Replace a key-to-value chain with a lookup

A conditional chain that maps a known set of keys to values is a lookup wearing the wrong clothes. Suppose you map each route name to a page title. As a conditional it is a ladder:

```text
type TitleOf<R> =
  R extends "home" ? "Home Page" :
  R extends "about" ? "About Us" :
  R extends "contact" ? "Contact" :
  never
```

The same mapping is clearer as an object type indexed by the key — the data and the lookup are separated, and adding a route is one line in the object:

```console runnable
$ cat > lookup.ts <<'EOF'
type Route = "home" | "about" | "contact"

type TitleOf<R extends Route> = {
  home: "Home Page"
  about: "About Us"
  contact: "Contact"
}[R]

const t: TitleOf<"about"> = "Home Page"
EOF

$ tsc --noEmit lookup.ts
lookup.ts(9,7): error TS2322: Type '"Home Page"' is not assignable to type '"About Us"'.
```

`TitleOf<"about">` is `"About Us"`, read straight out of the object by indexed access — the [[keyof-and-indexed-access]] technique. The object *is* the mapping; there is no ladder to walk. When your conditional chain is really a finite table from keys to values, this is almost always the better shape: it reads as data, it distributes over a union key for free, and a missing key is a type error rather than a silent fall-through to the `never` at the bottom.

## Know when to stop

Conditional types have a reputation for unreadability, and it is earned by chains that should have been something else. Three signals that a conditional has outgrown its tool:

- **It transforms every member of an object.** That is a mapped type, not a conditional. If you are writing `keyof` and rebuilding an object key by key inside a conditional, switch to [[mapped-types]].
- **It is a finite key-to-value table.** Use an indexed-access lookup, as above.
- **It nests more than about three deep, or repeats the same sub-condition.** Extract named helper types for the pieces, the way you would extract a function from a tangled `if`.

A conditional type is right for a genuine branch on an *open* type relationship — "is this `T` a function?", "does this extend `Error`?", "strip `null`." It is wrong as a general programming language for types. The discipline is the same one you apply to runtime code: when a type expression stops fitting in your head, give its parts names or reach for a clearer construct. Type code is read far more than it is written.

```mistakes
- **Inlining a long union into a condition.** `T extends string | number | boolean | ...` makes the reader decode the union first. Name it and test `T extends TheName`.
- **Writing a ladder for a finite key-to-value map.** A conditional chain that returns a literal per key is a lookup object indexed by the key. Use indexed access instead.
- **Rebuilding an object inside a conditional.** Transforming every key is a mapped type's job. A conditional that walks `keyof T` is the wrong tool.
- **Nesting five levels deep because it works.** It compiles and no one can read it. Extract named helper types, or rethink the shape, well before five rungs.
```

## Practice

```task
id: cs-extract-name
title: Tame a soup by naming it
goal: |
  Work in `~/lab/conditional-types`. A messy conditional inlines a long union. Write `tame.ts` that names the union and tests against the name: define `type Falsy = false | 0 | "" | null | undefined`, then `type IsFalsy<T> = T extends Falsy ? "falsy" : "truthy"`.

  Add two constants that pin the branches and must type-check:

  ```
  const a: IsFalsy<0> = "falsy"
  const b: IsFalsy<"hi"> = "truthy"
  ```

  The file must type-check cleanly:

  ```
  clean
  ```
setup: |
  mkdir -p /home/learner/lab/conditional-types
hints:
  - 'Name the union first: `type Falsy = false | 0 | "" | null | undefined`.'
  - 'Then the conditional reads `T extends Falsy ? "falsy" : "truthy"`.'
  - 'The literal `0` is a member of `Falsy`; `"hi"` is not.'
checks:
  - name: The named-union conditional resolves both ways
    run: cd /home/learner/lab/conditional-types && tsc --noEmit tame.ts && echo clean
    expect: clean
  - name: The union is named, not inlined in the condition
    run: cd /home/learner/lab/conditional-types && grep -q 'type Falsy =' tame.ts && grep -q 'T extends Falsy' tame.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/conditional-types
  cat > tame.ts <<'EOF'
  type Falsy = false | 0 | "" | null | undefined
  type IsFalsy<T> = T extends Falsy ? "falsy" : "truthy"

  const a: IsFalsy<0> = "falsy"
  const b: IsFalsy<"hi"> = "truthy"
  EOF
  tsc --noEmit tame.ts
  echo clean
```

```task
id: cs-lookup
title: Turn a chain into a lookup
goal: |
  Still in `~/lab/conditional-types`, replace a key-to-value conditional chain with an indexed-access lookup. Write `status.ts` with `type Code = 200 | 404 | 500` and `type StatusText<C extends Code> = { 200: "OK"; 404: "Not Found"; 500: "Error" }[C]`. (Name it `StatusText`, not `Text` — `Text` is a built-in DOM type and would collide.)

  Add a line `const x: StatusText<404> = "OK"` that stores the wrong text, and run `tsc --noEmit status.ts` to confirm the lookup resolved `StatusText<404>` to `"Not Found"`:

  ```
  status.ts(3,7): error TS2322: Type '"OK"' is not assignable to type '"Not Found"'.
  ```
setup: |
  mkdir -p /home/learner/lab/conditional-types
hints:
  - 'Build an object type keyed by the codes, then index it with `[C]`.'
  - 'No `extends ? :` ladder is needed — the object is the mapping.'
  - 'Storing `"OK"` under `Text<404>` forces the compiler to print `"Not Found"`.'
checks:
  - name: The lookup maps the code to its text
    run: cd /home/learner/lab/conditional-types && tsc --noEmit status.ts 2>&1 | grep -q "type '\"Not Found\"'" && echo ok
    expect: ok
  - name: It uses an indexed-access lookup, not a conditional chain
    run: cd /home/learner/lab/conditional-types && grep -q '}\[C\]' status.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/conditional-types
  cat > status.ts <<'EOF'
  type Code = 200 | 404 | 500
  type StatusText<C extends Code> = { 200: "OK"; 404: "Not Found"; 500: "Error" }[C]
  const x: StatusText<404> = "OK"
  EOF
  tsc --noEmit status.ts
```
